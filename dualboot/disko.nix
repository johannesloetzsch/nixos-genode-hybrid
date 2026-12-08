{ pkgs, lib, ... }:
let
  sculpt = import ../modules/genode/sculpt { inherit pkgs; };
  ver = "26.04"; # pinned latest for this image (declarative)
  bootTree = sculpt.${ver}; # $bootTree/boot/...
  mtools = pkgs.mtools;
  e2fsprogs = pkgs.e2fsprogs;
  coreutils = pkgs.coreutils;
  gnutar = pkgs.gnutar;
in
{
  # Weg A (build-time): seed GENODE + sync ESP sculpt dir on the finished image.
  # Runs host-side (disko postVM) after VM; image is $out/main.raw.
  # No mount/sudo: uses mtools (vfat ESP) + debugfs (ext2 GENODE).
  disko.imageBuilder.extraDependencies = [ bootTree mtools e2fsprogs coreutils gnutar pkgs.util-linux pkgs.jq ];
  disko.imageBuilder.extraPostVM = ''
    set -euo pipefail
    img="$out/main.raw"
    test -f "$img"

    # compute partition byte offsets dynamically (GPT)
    esp_start=$(${pkgs.util-linux}/bin/sfdisk -J "$img" | ${pkgs.jq}/bin/jq -r '.partitiontable.partitions[1].start')
    genode_start=$(${pkgs.util-linux}/bin/sfdisk -J "$img" | ${pkgs.jq}/bin/jq -r '.partitiontable.partitions[2].start')
    genode_size=$(${pkgs.util-linux}/bin/sfdisk -J "$img" | ${pkgs.jq}/bin/jq -r '.partitiontable.partitions[2].size')
    esp_offset=$(( esp_start * 512 ))
    genode_offset=$(( genode_start * 512 ))

    # ESP (vfat): copy sculpt boot tree and patch grub.cfg paths
    export MTOOLS_SKIP_CHECK=1
    ${mtools}/bin/mmd -i "$img@@$esp_offset" ::/sculpt || true
    ${mtools}/bin/mmd -i "$img@@$esp_offset" ::/sculpt/${ver} || true
    ${mtools}/bin/mcopy -s -i "$img@@$esp_offset" ${bootTree}/boot/. ::/sculpt/${ver}/
    # patch grub.cfg on ESP copy (/boot/ -> /sculpt/<ver>/)
    tmp=$(mktemp -d)
    ${mtools}/bin/mcopy -i "$img@@$esp_offset" ::/sculpt/${ver}/grub/grub.cfg "$tmp/grub.cfg"
    sed -i "s|/boot/|/sculpt/${ver}/|g" "$tmp/grub.cfg"
    grep -q "/sculpt/${ver}/bender" "$tmp/grub.cfg"
    ${mtools}/bin/mcopy -o -i "$img@@$esp_offset" "$tmp/grub.cfg" ::/sculpt/${ver}/grub/grub.cfg
    rm -rf "$tmp"
    echo "disko(postVM): synced Sculpt ${ver} to ESP /sculpt/${ver}"

    # GENODE (ext2): extract partition, modify via debugfs, write back
    genode_img=$(mktemp)
    dd if="$img" of="$genode_img" bs=512 skip="$genode_start" count="$genode_size" conv=fsync status=none
    ${e2fsprogs}/bin/debugfs -w "$genode_img" -R "mkdir boot" >/dev/null 2>&1 || true
    (cd ${bootTree} && find boot -type d | sort) | while read -r d; do
      ${e2fsprogs}/bin/debugfs -w "$genode_img" -R "mkdir /$d" >/dev/null 2>&1 || true
    done
    (cd ${bootTree} && find boot -type f -o -type l | sort) | while read -r f; do
      ${e2fsprogs}/bin/debugfs -w "$genode_img" -R "rm /$f" >/dev/null 2>&1 || true
      ${e2fsprogs}/bin/debugfs -w "$genode_img" -R "write ${bootTree}/$f /$f" >/dev/null
    done
    dd if="$genode_img" of="$img" bs=512 seek="$genode_start" count="$genode_size" conv=fsync,notrunc status=none
    rm -f "$genode_img"
    echo "disko(postVM): seeded GENODE /boot with Sculpt ${ver}"
  '';
  disko.memSize = 2048;

  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = "/dev/vda";
        imageSize = "6G";
        content = {
          type = "gpt";
          partitions = {
            BBP = {  # BIOS boot partition
              size = "1M";
              type = "EF02";  # for grub MBR
            };
            ESP = {  # EFI system partition
              size = "256M";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            GENODE = {
              size = "1G";
              content = {
                type = "filesystem";
                format = "ext2";
                extraArgs = [ "-L" "GENODE" ];
                mountpoint = "/genode/rw";
                mountOptions = [ "nofail" ];
              };
            };
            NIXOS = {
              size = "100%";
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
              };
            };
          };
        };
      };
    };
  };
}
