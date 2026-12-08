#!/usr/bin/env bash
set -euo pipefail

# send_monitor_cmd <sock> <cmd>
send_monitor_cmd() {
  local sock="$1" cmd="$2"
  perl -e 'use IO::Socket::UNIX; my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM, Peer=>$ARGV[0]) or die $!; print $s "$ARGV[1]\n"; select(undef,undef,undef,0.2); close $s;' "$sock" "$cmd"
}

# send_key <sock> <key> [delay]
send_key() {
  local sock="$1" key="$2" delay="${3:-0.15}"
  send_monitor_cmd "$sock" "sendkey $key"
  sleep "$delay"
}

# grub_select <sock> <downs_from_top>
# Normalizes to top (many ups), then goes down N and presses enter.
grub_select() {
  local sock="$1" downs="$2"
  local i
  for i in $(seq 1 12); do send_key "$sock" up 0.10; done
  for i in $(seq 1 "$downs"); do send_key "$sock" down 0.15; done
  send_key "$sock" ret 0.2
}
