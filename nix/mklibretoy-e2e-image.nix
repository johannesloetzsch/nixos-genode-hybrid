# mkLibreToy-built e2e image for nixos-genode-hybrid.
# Vertical slices: BIOS Linux (initrd-only proof) + Genode native (GENODE label).
# Linux uses LibreToy mkInitrd (busybox/base) — proven 3x3 initrd, no redundant custom initrd.
{ pkgs, mkLibreToyImage, mkInitrd, nixpkgs }:
let
  lib = pkgs.lib;

  # Proven LibreToy initrd (3x3 busybox/base): serial+VGA shell, QEMU keyboard modules/params.
  initrdDrv = mkInitrd { inherit pkgs; } {
    libretoy.initrd = {
      name = "e2e-busybox-base";
      variant = "busybox";
      profile = "base";
    };
  };

  bootTree = pkgs.runCommand "mklibretoy-e2e-boot" { } ''
    mkdir -p $out/nixos
    cp ${initrdDrv}/libretoy/boot/bzImage $out/nixos/bzImage
    cp ${initrdDrv}/libretoy/boot/initrd $out/nixos/initrd
    cp ${initrdDrv}/libretoy/boot/kernel-params $out/nixos/kernel-params
  '';

  # Genode native (first Genode slice): seed GENODE partition with sculpt boot tree.
  sculpt = import ../modules/genode/sculpt { inherit pkgs; };
  genodeVersion = "26.04";
  genodeBoot = pkgs.runCommand "mklibretoy-genode-boot-${genodeVersion}" { } ''
    mkdir -p $out/boot
    cp -a ${sculpt.${genodeVersion}}/boot/. $out/boot/
  '';

  readmeText = ''
=== nixos-genode-hybrid with mkLibreToyImage ===

This image is a first PoC of building a disk image using mkLibreToyImage for a minimal setup starting Genode.

Genode (native) is working (booted in QEMU and on real USB).

The additional initrd built by LibreToy's mkInitrd is another minimal PoC, not intended to be used. It spawns a root shell but does not include USB storage drivers to be of any use — for that look at LibreToy or yoloOS.

The setup is fully declarative and reproducibly built and includes run tests.

An alternative older version exists using diskoImageScripts.
'';

  image = mkLibreToyImage { inherit pkgs; } {
    modules = {
      libretoy.image = {
        name = "nixos-genode-hybrid";
        variant = "mklibretoy-bios-linux";
        version = "0.0.1";
        partitions = {
          BBP = { type = "EF02"; size = 1024 * 1024; };
          ESP = {
            type = "EF00"; size = 256 * 1024 * 1024;
            filesystem = { type = "vfat"; label = "ESP"; };
            contents = [ bootTree ];
          };
          GENODE = {
            type = "8300"; size = 1024 * 1024 * 1024;
            filesystem = { type = "ext2"; label = "GENODE"; };
            contents = [ genodeBoot ];
          };
          NIXOS = {
            type = "8300"; size = 32 * 1024 * 1024;
            filesystem = { type = "ext4"; label = "NIXOS"; };
          };
        };
        bootloader.grubConfig = ''
          serial --unit=0 --speed=115200
          terminal_input console serial
          terminal_output console serial
          set default="NixOS (mkLibreToy, initrd)"
          set timeout=5

          menuentry "NixOS (mkLibreToy, initrd)" {
            insmod fat
            insmod part_gpt
            search --no-floppy --set=root --file /nixos/bzImage
            linux /nixos/bzImage ${initrdDrv.kernelParams}
            initrd /nixos/initrd
          }

          menuentry 'Genode (native, GENODE label)' {
            savedefault
            search --no-floppy --set=root --label GENODE --hint hd0,gpt3
            configfile /boot/grub/grub.cfg
          }
        '';
      };
    };
    inherit readmeText;
  };
in
image
