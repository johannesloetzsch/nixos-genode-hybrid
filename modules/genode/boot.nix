## GRUB entries for Genode (4 boot chains) + BIOS/EFI hybrid.
## Adapted from nixos-genode-hybrid main + e8663f3 + wip loopback.
{ config, lib, pkgs, ... }:
let
  cfg = config.genode.boot;
  install = config.genode.install;

  sculpt = import ./sculpt { inherit pkgs; };
  versions = import ./sculpt/versions.nix;
  verify = import ./sculpt/verify.nix { inherit pkgs; };

  # verified raw image (contains sculpt.img symlink) for loopback entry
  sculptImg = name:
    let v = versions.${name};
    in verify {
      inherit name;
      inherit (v) imgUrl imgSha256 sigSha256;
      sigUrl = v.imgUrl + ".asc";
    };

  espEntry = label: version: ''
    menuentry '${label}' {
      savedefault
      search --no-floppy --set=root --file /sculpt/${version}/grub/grub.cfg
      configfile /sculpt/${version}/grub/grub.cfg
    }
  '';

  loopbackEntry = label: version: ''
    menuentry '${label}' {
      savedefault
      search --no-floppy --set=root --file /iso/sculpt-${version}.img
      loopback loop /iso/sculpt-${version}.img
      set root=(loop,gpt3)
      configfile /boot/grub/grub.cfg
    }
  '';

  nativeEntry = ''
    menuentry 'Genode (native, GENODE label)' {
      savedefault
      search --no-floppy --set=root --label GENODE --hint hd0,gpt3
      set gfxpayload="0x0x32"
      insmod gfxterm
      terminal_output gfxterm
      insmod gfx_background
      insmod png
      background_image -m center /boot/boot.png
      configfile /boot/grub/grub.cfg
    }
  '';

  legacyExtractedEntry = ''
    menuentry 'Genode (legacy-extracted, hd0,gpt3)' {
      savedefault
      set root=(hd0,gpt3)
      set gfxpayload="0x0x32"
      insmod gfxterm
      terminal_output gfxterm
      insmod gfx_background
      insmod png
      background_image -m center /boot/boot.png
      configfile /boot/grub/grub.cfg
    }
  '';

  entries =
    nativeEntry
    + lib.optionalString install.useLatestVersion (espEntry "Genode (${install.latestVersion} - latest, ESP)" install.latestVersion)
    + lib.concatMapStrings (v: espEntry "Genode (${v}, ESP)" v) install.extraVersions
    + lib.optionalString install.useLatestVersion (loopbackEntry "Genode (${install.latestVersion} - loopback img)" install.latestVersion)
    + legacyExtractedEntry;
in
{
  options.genode.boot.enable = lib.mkEnableOption "GRUB entries for Genode (4 chains)";

  config = lib.mkIf cfg.enable {
    boot.loader.timeout = 10;
    boot.loader.efi.canTouchEfiVariables = !config.boot.loader.grub.efiInstallAsRemovable;
    boot.loader.systemd-boot.enable = false;

    boot.loader.grub = {
      enable = true;
      efiSupport = true;
      efiInstallAsRemovable = true;
      # BIOS hybrid: whole disk (disko VM uses /dev/vda). Do NOT use ESP partlabel for BIOS.
      devices = [ "/dev/vda" ];
      forceInstall = true; # allow blocklists
      extraEntriesBeforeNixOS = true;
      extraEntries = entries;
      # default = "saved"; # disabled: bad for automated tests / deterministic selection
      splashMode = "normal";
      configurationLimit = 10;

      # serial debug (append keeps VGA/GUI)
      extraConfig = ''
        serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1
        terminal_input --append serial
        terminal_output --append serial
      '';

      # Weg A (build-time): loopback image on ESP
      extraFiles = lib.optionalAttrs install.useLatestVersion {
        "iso/sculpt-${install.latestVersion}.img" = "${sculptImg install.latestVersion}/sculpt.img";
      };
    };
  };
}
