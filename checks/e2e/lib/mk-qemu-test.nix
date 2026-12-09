{ pkgs, image }:
{ name, kind, firmware ? "bios", grubDowns, timeout ? 120, genodeTimeout ? 60, expectedGrub ? "" }:
let
  oracle = ../oracle/sculpt_gui_oracle.pl;
  runTest = ./run-test.sh;
  # Pinned OVMF: nixpkgs c5553051 (OVMF 202611) breaks EFI Genode loopback
  # (GRUB->NOVA handoff, then no GUI/OVMF #PF symptom class) while OVMF 202411
  # from 2795c506 is green. qemu/image remained on current nixpkgs (validated).
  # Evidence: plan/genode-bisect/facts/input-bisect-nixpkgs-prev-lock-2795c506-disko-master-kept.md
  # and runtime split experiments (old-qemu+old-ovmf PASS, new-qemu+old-ovmf PASS).
  pkgsOvmf = import (builtins.fetchTree {
    type = "github"; owner = "NixOS"; repo = "nixpkgs";
    rev = "2795c506fe8fb7b03c36ccb51f75b6df0ab2553f";
    narHash = "sha256-W7lqHp0qZiENCDwUZ5EX/lNhxjMdNapFnbErcbnP11Q=";
  }) { system = pkgs.stdenv.hostPlatform.system; };
  ovmf = pkgsOvmf.OVMF.fd;
in
pkgs.runCommand "e2e-${name}" {
  requiredSystemFeatures = [ "kvm" ];
  nativeBuildInputs = [ pkgs.qemu_kvm pkgs.perl pkgs.coreutils pkgs.gnugrep pkgs.procps ];
  inherit kind firmware grubDowns timeout genodeTimeout image expectedGrub;
  QEMU = "${pkgs.qemu_kvm}/bin/qemu-system-x86_64";
  ORACLE = "${oracle}";
  OVMF_CODE = "${ovmf}/FV/OVMF_CODE.fd";
  OVMF_VARS = "${ovmf}/FV/OVMF_VARS.fd";
} ''
  set -euo pipefail
  mkdir -p $out
  work=$(mktemp -d)
  # qcow2 overlay: avoids copying 6G raw image per check (small file, ms).
  # Alternative (not used): QEMU `-snapshot` (no qemu-img step, temp discard overlay).
  # qcow2 kept because overlay file is explicit/measurable and can be inspected for
  # later write-heavy/debug tests.
  t_qcow0=$(date +%s%N)
  ${pkgs.qemu_kvm}/bin/qemu-img create -f qcow2 -F raw -b "$image" "$work/disk.qcow2" >/dev/null
  t_qcow1=$(date +%s%N)
  qcow_ms=$(( (t_qcow1 - t_qcow0) / 1000000 ))
  echo "PREP:qcow-overlay ''${qcow_ms}ms image=$image out=$work/disk.qcow2" | tee "$out/prep.log"
  export IMAGE="$work/disk.qcow2"
  export OUT="$out"
  export KIND="$kind"
  export FIRMWARE="$firmware"
  export GRUB_DOWNS="$grubDowns"
  export TIMEOUT_S="$timeout"
  export GENODE_TIMEOUT_S="$genodeTimeout"
  export EXPECTED_GRUB="$expectedGrub"
  export QEMU="$QEMU"
  export ORACLE="$ORACLE"
  export OVMF_CODE="$OVMF_CODE"
  export OVMF_VARS="$OVMF_VARS"
  bash ${runTest}
''
