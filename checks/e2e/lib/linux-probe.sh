#!/usr/bin/env bash
set -euo pipefail
# Run basic Linux payload via QEMU monitor sendkey on an already-logged-in root shell.
# Args: <mon_sock> <sendkey_helper_not_used>  (kept simple; uses perl inline)
SOCK="$1"
type_cmd() {
  local text="$1"
  perl -e '
use IO::Socket::UNIX; use strict; use warnings;
my $sock=$ARGV[0]; my $text=$ARGV[1];
my %map=(" "=>"spc","-"=>"minus","/"=>"slash","."=>"dot",":"=>"shift-semicolon","_"=>"shift-minus","="=>"equal","|"=>"shift-backslash",">"=>"shift-dot","<"=>"shift-comma");
sub sk{ my($s,$k)=@_; print $s "sendkey $k\n"; select(undef,undef,undef,0.03); }
my $s=IO::Socket::UNIX->new(Type=>SOCK_STREAM, Peer=>$sock) or die $!;
for my $c (split //,$text){
  my $k;
  if($c =~ /[a-z]/){ $k=$c } elsif($c =~ /[A-Z]/){ $k="shift-".lc($c) } elsif($c =~ /[0-9]/){ $k=$c }
  elsif(exists $map{$c}){ $k=$map{$c} } elsif($c eq "\n"){ $k="ret" } else { next }
  sk($s,$k);
}
close $s;' "$SOCK" "$text"
}

type_cmd "systemd-analyze
"
sleep 3
type_cmd "findmnt /genode/rw
"
sleep 1
type_cmd "df -h / /boot /genode/rw
"
sleep 1
type_cmd "systemctl status genode-install.service --no-pager -l | tail -10
"
sleep 3
type_cmd "echo E2E_LINUX_OK
"
sleep 2
