#!/usr/bin/env bash
set -euo pipefail

# env/args:
# KIND=linux|genode
# FIRMWARE=bios|efi
# GRUB_DOWNS=<n>
# TIMEOUT_S=<n>          (linux/login/probe window; genode uses GENODE_TIMEOUT_S)
# GENODE_TIMEOUT_S=<n>   (default 60; fast-success exits earlier on GUI PASS)
# EXPECTED_GRUB=<substr> (optional but recommended; asserted in serial before boot)
# QEMU=... OVMF_CODE=... IMAGE=... ORACLE=... OUT=...

: "${KIND:?}" "${FIRMWARE:?}" "${GRUB_DOWNS:?}" "${TIMEOUT_S:?}" "${QEMU:?}" "${IMAGE:?}" "${ORACLE:?}" "${OUT:?}"
GENODE_TIMEOUT_S="${GENODE_TIMEOUT_S:-60}"
EXPECTED_GRUB="${EXPECTED_GRUB:-}"
mkdir -p "$OUT"
SERIAL="$OUT/serial.log"
SER_SOCK="$OUT/ser.sock"
MON="$OUT/mon.sock"
SCREEN="$OUT/screen.ppm"
QLOG="$OUT/qemu.log"
EVENTS="$OUT/events.log"

ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "$(ts) $*" | tee -a "$EVENTS"; }
fail() { log "FAIL:$*"; echo "FAIL:$*" >&2; exit 1; }
loadavg() { awk '{print $1"/"$2"/"$3}' /proc/loadavg 2>/dev/null || echo "na"; }
ncpus() { nproc 2>/dev/null || echo 1; }
log_load() { log "INFO:load avg=$(loadavg) nproc=$(ncpus)${1:+ $1}"; }

drive_fmt=raw
case "$IMAGE" in *.qcow2) drive_fmt=qcow2 ;; esac
# Alternative (not used): add QEMU `-snapshot` for ephemeral writes (no overlay file).
# qcow2 overlay is used when IMAGE is *.qcow2 (explicit, inspectable for debug).
QARGS=(
  -display none -vga std
  -accel kvm -cpu host -machine q35 -m 1024
  -drive "format=${drive_fmt},file=$IMAGE"
  -serial "unix:$SER_SOCK,server,nowait"
  -netdev user,id=net0 -device e1000,netdev=net0
  -monitor "unix:$MON,server,nowait"
  -no-reboot
)
if [ "$FIRMWARE" = "efi" ]; then
  : "${OVMF_CODE:?}" "${OVMF_VARS:?}"
  cp "$OVMF_VARS" "$OUT/OVMF_VARS.fd"
  chmod +w "$OUT/OVMF_VARS.fd"
  QARGS+=( -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE" -drive "if=pflash,format=raw,file=$OUT/OVMF_VARS.fd" )
fi

log "START kind=$KIND firmware=$FIRMWARE grub_downs=$GRUB_DOWNS timeout_s=$TIMEOUT_S genode_timeout_s=$GENODE_TIMEOUT_S expected_grub=${EXPECTED_GRUB:-<none>}"
log "QEMU=$QEMU"
log "IMAGE=$IMAGE"
log_load "phase=start"

timeout "$((TIMEOUT_S + 60))" "$QEMU" "${QARGS[@]}" >"$QLOG" 2>&1 &
QPID=$!
cleanup() {
  set +e
  kill "$QPID" 2>/dev/null || true
  kill "${SERPID:-}" 2>/dev/null || true
  # keep logs for debugging; remove only sockets/fifos
  rm -f "$MON" "$SER_SOCK" "$SER_IN" 2>/dev/null || true
}
trap cleanup EXIT

# wait for sockets
for i in $(seq 1 50); do [ -S "$MON" ] && break; sleep 0.2; done
[ -S "$MON" ] || fail "no monitor socket"
for i in $(seq 1 50); do [ -S "$SER_SOCK" ] && break; sleep 0.2; done
[ -S "$SER_SOCK" ] || fail "no serial socket"
log "sockets ready"

# serial reader: connect once, capture to file, and allow sending commands
SER_IN="$OUT/ser.in"
: > "$SERIAL"
: > "$SER_IN"
touch "$SER_IN"
perl -e '
use IO::Socket::UNIX; use IO::Select; use strict; use warnings;
my ($sock,$log,$in)=@ARGV;
my $s;
for(1..100){ $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$sock); last if $s; select(undef,undef,undef,0.2); }
die "no serial sock" unless $s;
$s->blocking(0);
open my $lf, ">>", $log or die $!;
open my $inf, "<", $in or die $!;
my $sel=IO::Select->new($s);
while(1){
  if($sel->can_read(0.2)){
    my $buf=""; my $n=sysread($s,$buf,8192);
    last if !defined($n) || $n==0;
    print $lf $buf; $lf->flush();
  }
  my $pos=tell($inf);
  my $line=<$inf>;
  if(defined $line){ print $s $line; $s->flush(); }
  else { seek($inf,$pos,0); }
}
close $lf; close $inf;
' "$SER_SOCK" "$SERIAL" "$SER_IN" >"$OUT/serial-reader.log" 2>&1 &
SERPID=$!
log "serial reader pid=$SERPID"

# wait for GRUB
start=$(date +%s)
while [ $(( $(date +%s) - start )) -lt 60 ]; do
  if grep -aq "GNU GRUB" "$SERIAL" 2>/dev/null; then break; fi
  sleep 0.5
done
grep -aq "GNU GRUB" "$SERIAL" || { tail -n 60 "$SERIAL" >&2 || true; fail "no GRUB menu on serial (60s)"; }
log "PASS:grub-menu"

send_mon() {
  local cmd="$1"
  perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$ARGV[0]) or die $!; print $s "$ARGV[1]\n"; close $s;' "$MON" "$cmd"
}

# select entry (monitor sendkey; serial is observed for assertion)
sleep 1
for i in $(seq 1 12); do send_mon "sendkey up"; sleep 0.1; done
for i in $(seq 1 "$GRUB_DOWNS"); do send_mon "sendkey down"; sleep 0.15; done
sleep 1
cp "$SERIAL" "$OUT/serial-grub-selection.log" 2>/dev/null || true
log "INFO:grub keys sent (downs=$GRUB_DOWNS)"

# assert selected entry if expected label provided
if [ -n "$EXPECTED_GRUB" ]; then
  # GRUB ANSI menu marks selected entry with '*' (e.g. *Genode (...loopback img) )
  if grep -aqF "*${EXPECTED_GRUB}" "$SERIAL" 2>/dev/null; then
    log "PASS:grub-selected expected='${EXPECTED_GRUB}'"
  else
    log "WARN:expected grub highlight not found in serial: ${EXPECTED_GRUB}"
    echo "--- serial tail ---" >&2
    tail -n 60 "$SERIAL" >&2 || true
    fail "grub selection mismatch (expected highlight '*${EXPECTED_GRUB}')"
  fi
fi

send_mon "sendkey ret"
log "INFO:grub enter sent"

if [ "$KIND" = "linux" ]; then
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$TIMEOUT_S" ]; do
    if grep -aq "nixos-genode-hybrid login:" "$SERIAL" 2>/dev/null; then break; fi
    if grep -aqE "Kernel panic|not syncing" "$SERIAL" 2>/dev/null; then
      tail -n 80 "$SERIAL" >&2 || true
      fail "linux panic"
    fi
    sleep 1
  done
  grep -aq "nixos-genode-hybrid login:" "$SERIAL" || { tail -n 80 "$SERIAL" >&2 || true; fail "no linux login within ${TIMEOUT_S}s"; }
  log "PASS:linux-login"
  sleep 3
  echo "root" >> "$SER_IN"
  sleep 3
  echo "echo E2E_START" >> "$SER_IN"
  sleep 1
  echo "systemctl is-active genode-install.service" >> "$SER_IN"
  sleep 2
  echo "findmnt -n /genode/rw" >> "$SER_IN"
  sleep 1
  echo "df -h / /boot /genode/rw" >> "$SER_IN"
  sleep 1
  echo "echo E2E_DONE" >> "$SER_IN"
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt 30 ]; do
    if grep -aq "E2E_DONE" "$SERIAL" 2>/dev/null; then break; fi
    sleep 1
  done
  grep -aq "E2E_DONE" "$SERIAL" || { tail -n 100 "$SERIAL" >&2 || true; fail "probe did not complete"; }
  grep -aq "active" "$SERIAL" || { tail -n 100 "$SERIAL" >&2 || true; fail "genode-install not active"; }
  grep -aq "/genode/rw" "$SERIAL" || { tail -n 100 "$SERIAL" >&2 || true; fail "/genode/rw not mounted"; }
  log "PASS:linux-probes"
  echo "RESULT=PASS" > "$OUT/result"
  exit 0
fi

if [ "$KIND" = "linux-initrd" ]; then
  # Minimal proof for BIOS-Linux slice: GRUB loaded kernel+initrd and kernel started.
  # Does not require a mounted NixOS root or login/services.
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$TIMEOUT_S" ]; do
    if grep -aqE "Run /init as init process|Freeing unused kernel memory|Welcome to emergency mode|Emergency shell|LIBRETOY-LIVE-READY" "$SERIAL" 2>/dev/null; then break; fi
    if grep -aqE "Kernel panic - not syncing|not syncing: VFS: Unable to mount root fs" "$SERIAL" 2>/dev/null; then
      # VFS panic is still evidence kernel+initrd started; record as distinct failure.
      tail -n 120 "$SERIAL" >&2 || true
      fail "linux-initrd panic after kernel/initrd handoff"
    fi
    sleep 1
  done
  if grep -aqE "Run /init as init process|Freeing unused kernel memory|Welcome to emergency mode|Emergency shell|LIBRETOY-LIVE-READY" "$SERIAL" 2>/dev/null; then
    log "PASS:linux-initrd-started"
    echo "RESULT=PASS" > "$OUT/result"
    exit 0
  fi
  tail -n 120 "$SERIAL" >&2 || true
  fail "no linux initrd marker within ${TIMEOUT_S}s"
fi

if [ "$KIND" = "linux-initrd-shell" ]; then
  # Stronger proof: shell is interactive on serial and can execute a command.
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$TIMEOUT_S" ]; do
    if grep -aq "LIBRETOY-LIVE-READY" "$SERIAL" 2>/dev/null; then break; fi
    if grep -aqE "Kernel panic - not syncing|not syncing: VFS: Unable to mount root fs" "$SERIAL" 2>/dev/null; then
      tail -n 120 "$SERIAL" >&2 || true
      fail "linux-initrd-shell panic after kernel/initrd handoff"
    fi
    sleep 1
  done
  grep -aq "LIBRETOY-LIVE-READY" "$SERIAL" || { tail -n 120 "$SERIAL" >&2 || true; fail "no LIBRETOY-LIVE-READY within ${TIMEOUT_S}s"; }
  log "PASS:linux-initrd-started"
  sleep 2
  echo 'echo "__E2E_PWD__$(pwd)__"' >> "$SER_IN"
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt 30 ]; do
    if grep -aq "__E2E_PWD__/" "$SERIAL" 2>/dev/null; then break; fi
    sleep 1
  done
  grep -aq "__E2E_PWD__/" "$SERIAL" || { tail -n 120 "$SERIAL" >&2 || true; fail "shell command did not return expected pwd output"; }
  log "PASS:linux-initrd-shell-pwd"
  echo "RESULT=PASS" > "$OUT/result"
  exit 0
fi

if [ "$KIND" = "genode" ]; then
  start=$(date +%s)
  attempt=0
  ncpu=$(ncpus)
  # GUI appears ~8-15s after boot in green cases; delay first sample to avoid
  # wasting oracle budget on an always-too-early t=0 screenshot while still
  # catching ready GUI early (fast-success, usually 1st or 2nd sample).
  initial_delay="${GENODE_INITIAL_DELAY_S:-8}"
  log "INFO:genode initial_delay=${initial_delay}s (then poll every ~3s)"
  sleep "$initial_delay"
  while [ $(( $(date +%s) - start )) -lt "$GENODE_TIMEOUT_S" ]; do
    attempt=$((attempt+1))
    t_screendump_req=$(date +%s)
    send_mon "screendump $SCREEN" || true
    sleep 1
    t_screendump_done=$(date +%s)
    ppm_info="missing"
    if [ -f "$SCREEN" ]; then ppm_info="size=$(stat -c%s "$SCREEN" 2>/dev/null || echo na)"; fi
    if [ -f "$SCREEN" ]; then
      t_oracle_start=$(date +%s)
      if perl "$ORACLE" "$SCREEN" --mode auto > "$OUT/oracle.txt" 2>&1; then
        t_oracle_end=$(date +%s)
        primary=$(grep -o 'PRIMARY=[A-Z_]*' "$OUT/oracle.txt" | head -1 || true)
        la=$(loadavg); la1=$(echo "$la" | cut -d/ -f1)
        log "oracle attempt=$attempt elapsed=$(( $(date +%s)-start ))s ${primary:-PRIMARY=unknown} load=${la} nproc=${ncpu} screendump=${t_screendump_req}-${t_screendump_done}s oracle=${t_oracle_start}-${t_oracle_end}s ppm=${ppm_info}"
        # warn on high load (flaky-risk): >75% of nproc is enough to slow oracle/QEMU
        awk -v l="$la1" -v n="$ncpu" 'BEGIN{if(l+0>n*0.75) exit 0; exit 1}' && log "WARN:high-load loadavg1=$la1 nproc=$ncpu (flaky-risk)" || true
        if grep -q "PRIMARY=SCULPT_GUI_REFERENCE_PASS\|PRIMARY=SCULPT_GUI_CONFIGURED_PASS" "$OUT/oracle.txt"; then
          cp "$SCREEN" "$OUT/screen-pass.ppm" 2>/dev/null || true
          log "PASS:genode-gui attempt=$attempt elapsed=$(( $(date +%s)-start ))s"
          echo "RESULT=PASS" > "$OUT/result"
          exit 0
        fi
      else
        t_oracle_end=$(date +%s)
        la=$(loadavg)
        log "oracle attempt=$attempt elapsed=$(( $(date +%s)-start ))s oracle-error load=${la} nproc=${ncpu} screendump=${t_screendump_req}-${t_screendump_done}s oracle=${t_oracle_start}-${t_oracle_end}s ppm=${ppm_info}"
      fi
      # keep last few snapshots for debugging
      if [ $((attempt % 5)) -eq 0 ]; then cp "$SCREEN" "$OUT/screen-a${attempt}.ppm" 2>/dev/null || true; fi
      if grep -q "PRIMARY=KNOWN_ERROR_BLACK_SCREEN_PASS" "$OUT/oracle.txt" 2>/dev/null; then
        cp "$SCREEN" "$OUT/screen-known-error.ppm" 2>/dev/null || true
        cat "$OUT/oracle.txt" >&2 || true
        echo "--- serial tail ---" >&2
        tail -n 60 "$SERIAL" >&2 || true
        fail "known black-screen/error state (attempt=$attempt)"
      fi
    else
      log "oracle attempt=$attempt elapsed=$(( $(date +%s)-start ))s screendump-missing load=$(loadavg) nproc=${ncpu}"
    fi
    sleep 2
  done
  cp "$SCREEN" "$OUT/screen-timeout.ppm" 2>/dev/null || true
  log_load "phase=timeout"
  la=$(loadavg); la1=$(echo "$la" | cut -d/ -f1); ncpu=$(ncpus)
  last_primary="unknown"
  [ -f "$OUT/oracle.txt" ] && last_primary=$(grep -o 'PRIMARY=[A-Z_]*' "$OUT/oracle.txt" | head -1 | cut -d= -f2)
  [ -f "$OUT/oracle.txt" ] && { echo "--- oracle ---" >&2; tail -n 60 "$OUT/oracle.txt" >&2 || true; }
  echo "--- serial tail ---" >&2
  tail -n 80 "$SERIAL" >&2 || true
  if awk -v l="$la1" -v n="$ncpu" 'BEGIN{exit !(l+0>n*0.75)}'; then
    echo "HINT:high-load loadavg1=$la1 > 75% of nproc=$ncpu (flaky-risk). For diagnosis rerun isolated: nix build -L .#checks.x86_64-linux.<name> --max-jobs 1" >&2
  fi
  echo "ARTIFACTS: $OUT/events.log $OUT/serial.log $OUT/screen-timeout.ppm $OUT/oracle.txt" >&2
  fail "genode timeout after ${GENODE_TIMEOUT_S}s (no GUI PASS). last=${last_primary} attempts=${attempt} loadavg=${la} nproc=${ncpu}"
fi

fail "unknown KIND=$KIND"
