{ config, lib, pkgs, ... }:
{
  imports = [
    ../modules/genode/install.nix
    ../modules/genode/boot.nix
  ];

  genode.install = {
    enable = true;
    target = "/genode/rw";   # nofail mount; service checks mountpoint -q
    espPath = "/boot";
    latestVersion = "26.04"; # pinned (main versions.nix); 25.04 used in e8663f3 script
    useLatestVersion = true;
    extraVersions = [ ];
    force = false;
  };

  genode.boot.enable = true;
}
