{ pkgs, image }:
{ name, kind, firmware ? "bios", grubDowns, timeout ? 120 }:
let
  oracle = ../oracle/sculpt_gui_oracle.pl;
  runTest = ./run-test.sh;
  ovmf = pkgs.OVMF.fd;
in
pkgs.runCommand "e2e-${name}" {
  requiredSystemFeatures = [ "kvm" ];
  nativeBuildInputs = [ pkgs.qemu_kvm pkgs.perl pkgs.coreutils pkgs.gnugrep pkgs.procps ];
  inherit kind firmware grubDowns timeout image;
  QEMU = "${pkgs.qemu_kvm}/bin/qemu-system-x86_64";
  ORACLE = "${oracle}";
  OVMF_CODE = "${ovmf}/FV/OVMF_CODE.fd";
  OVMF_VARS = "${ovmf}/FV/OVMF_VARS.fd";
} ''
  set -euo pipefail
  mkdir -p $out
  work=$(mktemp -d)
  cp "$image" "$work/main.raw"
  chmod +w "$work/main.raw"
  export IMAGE="$work/main.raw"
  export OUT="$out"
  export KIND="$kind"
  export FIRMWARE="$firmware"
  export GRUB_DOWNS="$grubDowns"
  export TIMEOUT_S="$timeout"
  export QEMU="$QEMU"
  export ORACLE="$ORACLE"
  export OVMF_CODE="$OVMF_CODE"
  export OVMF_VARS="$OVMF_VARS"
  bash ${runTest}
''
