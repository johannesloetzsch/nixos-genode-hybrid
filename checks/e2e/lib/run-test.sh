#!/usr/bin/env bash
set -euo pipefail

# env/args:
# KIND=linux|genode
# FIRMWARE=bios|efi
# GRUB_DOWNS=<n>
# TIMEOUT_S=<n>
# QEMU=... OVMF_CODE=... IMAGE=... ORACLE=... OUT=...

: "${KIND:?}" "${FIRMWARE:?}" "${GRUB_DOWNS:?}" "${TIMEOUT_S:?}" "${QEMU:?}" "${IMAGE:?}" "${ORACLE:?}" "${OUT:?}"
mkdir -p "$OUT"
SERIAL="$OUT/serial.log"
SER_SOCK="$OUT/ser.sock"
MON="$OUT/mon.sock"
SCREEN="$OUT/screen.ppm"
QLOG="$OUT/qemu.log"

QARGS=(
  -display none -vga std
  -accel kvm -cpu host -machine q35 -m 1024
  -drive "format=raw,file=$IMAGE"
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

timeout "$((TIMEOUT_S + 30))" "$QEMU" "${QARGS[@]}" >"$QLOG" 2>&1 &
QPID=$!
cleanup() { kill "$QPID" 2>/dev/null || true; kill "$SERPID" 2>/dev/null || true; rm -f "$MON" "$SER_SOCK" "$SER_IN" 2>/dev/null || true; }
trap cleanup EXIT

# wait for sockets
for i in $(seq 1 50); do [ -S "$MON" ] && break; sleep 0.2; done
[ -S "$MON" ] || { echo "FAIL:no monitor socket" >&2; exit 1; }
for i in $(seq 1 50); do [ -S "$SER_SOCK" ] && break; sleep 0.2; done
[ -S "$SER_SOCK" ] || { echo "FAIL:no serial socket" >&2; exit 1; }

# serial reader: connect once, capture to file, and allow sending commands
# We use a perl helper process.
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
  # send any queued input lines
  my $pos=tell($inf);
  my $line=<$inf>;
  if(defined $line){ print $s $line; $s->flush(); }
  else { seek($inf,$pos,0); }
}
close $lf; close $inf;
' "$SER_SOCK" "$SERIAL" "$SER_IN" >"$OUT/serial-reader.log" 2>&1 &
SERPID=$!

# wait for GRUB
start=$(date +%s)
while [ $(( $(date +%s) - start )) -lt 60 ]; do
  if grep -aq "GNU GRUB" "$SERIAL" 2>/dev/null; then break; fi
  sleep 0.5
done
grep -aq "GNU GRUB" "$SERIAL" || { echo "FAIL:no GRUB menu" >&2; tail -n 40 "$SERIAL" >&2 || true; exit 1; }
echo "PASS:grub-menu"

# select entry
sleep 1
for i in $(seq 1 12); do perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$ARGV[0]) or die $!; print $s "sendkey up\n"; close $s;' "$MON"; sleep 0.1; done
for i in $(seq 1 "$GRUB_DOWNS"); do perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$ARGV[0]) or die $!; print $s "sendkey down\n"; close $s;' "$MON"; sleep 0.15; done
perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$ARGV[0]) or die $!; print $s "sendkey ret\n"; close $s;' "$MON"
echo "INFO:selected grub_downs=$GRUB_DOWNS"

if [ "$KIND" = "linux" ]; then
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$TIMEOUT_S" ]; do
    if grep -aq "nixos-genode-hybrid login:" "$SERIAL" 2>/dev/null; then break; fi
    if grep -aqE "Kernel panic|not syncing" "$SERIAL" 2>/dev/null; then
      echo "FAIL:linux panic" >&2; tail -n 60 "$SERIAL" >&2 || true; exit 1
    fi
    sleep 1
  done
  grep -aq "nixos-genode-hybrid login:" "$SERIAL" || { echo "FAIL:no linux login" >&2; tail -n 60 "$SERIAL" >&2 || true; exit 1; }
  echo "PASS:linux-login"
  sleep 3
  # send commands over serial (bidirectional)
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
  grep -aq "E2E_DONE" "$SERIAL" || { echo "FAIL:probe did not complete" >&2; tail -n 80 "$SERIAL" >&2 || true; exit 1; }
  grep -aq "active" "$SERIAL" || { echo "FAIL:genode-install not active" >&2; tail -n 80 "$SERIAL" >&2 || true; exit 1; }
  grep -aq "/genode/rw" "$SERIAL" || { echo "FAIL:/genode/rw not mounted" >&2; tail -n 80 "$SERIAL" >&2 || true; exit 1; }
  echo "PASS:linux-probes"
  echo "RESULT=PASS" > "$OUT/result"
  exit 0
fi

if [ "$KIND" = "genode" ]; then
  start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$TIMEOUT_S" ]; do
    perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$ARGV[0]) or die $!; print $s "screendump $ARGV[1]\n"; close $s;' "$MON" "$SCREEN" || true
    sleep 2
    if [ -f "$SCREEN" ]; then
      if perl "$ORACLE" "$SCREEN" --mode auto > "$OUT/oracle.txt" 2>&1; then
        if grep -q "PRIMARY=SCULPT_GUI_REFERENCE_PASS\|PRIMARY=SCULPT_GUI_CONFIGURED_PASS" "$OUT/oracle.txt"; then
          echo "PASS:genode-gui"
          echo "RESULT=PASS" > "$OUT/result"
          exit 0
        fi
      fi
      if [ $(( $(date +%s) - start )) -gt 30 ] && grep -q "PRIMARY=KNOWN_ERROR_BLACK_SCREEN_PASS" "$OUT/oracle.txt" 2>/dev/null; then
        echo "FAIL:known black-screen/error state" >&2
        cat "$OUT/oracle.txt" >&2 || true
        exit 1
      fi
    fi
    sleep 3
  done
  echo "FAIL:genode timeout" >&2
  [ -f "$OUT/oracle.txt" ] && tail -n 40 "$OUT/oracle.txt" >&2 || true
  exit 1
fi

echo "FAIL:unknown KIND=$KIND" >&2
exit 1
