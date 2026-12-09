{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./genode-bootloader.nix
    ../nix/shared/default.nix
  ];

  networking.hostName = "nixos-genode-hybrid";
  networking.networkmanager.enable = true;
  networking.useDHCP = lib.mkDefault true;

  # QEMU debug: serial console + root autologin (test image only)
  boot.kernelParams = [ "console=ttyS0,115200n8" "console=tty1" ];
  services.getty.autologinUser = "root";
  systemd.services."serial-getty@ttyS0" = {
    enable = true;
    wantedBy = [ "getty.target" ];
    serviceConfig.Restart = "always";
  };

  # USB boot (HW stick): initrd needs storage/USB drivers for root-on-USB
  boot.initrd.availableKernelModules = [
    "ahci" "sd_mod" "sr_mod"
    "usb_storage" "uas" "xhci_pci" "ehci_pci" "uhci_hcd"
    "virtio_pci" "virtio_blk" "virtio_scsi"
  ];
  # emergency shell without password (debug/rescue)
  #boot.initrd.systemd.enable = true;
  boot.initrd.systemd.emergencyAccess = true;

  environment.systemPackages = with pkgs; [
    tmux git vim wget htop
  ];

  programs.vim = {
    enable = true;
    defaultEditor = true;
  };

  services.xserver.enable = false;

  users.users."user" = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    initialPassword = "user";
  };

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "prohibit-password";

  system.stateVersion = "25.05";
}
