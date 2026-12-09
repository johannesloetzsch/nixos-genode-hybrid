{ config, lib, pkgs, ... }:
{
  imports = [
    ./opinionated/default_specialisation.nix
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Kopiert gesamten Flake-Source nach /etc/nixos-original.
  # Konsequenz: jede getrackte Repo-Änderung ändert diesen Store-Pfad und
  # invalidiert damit nixos-system/disko-image/e2e-image (teure Rebuilds).
  # Gegenmaßnahme aktuell: imageSrc-Filter in flake.nix/nix/image-source.nix.
  # Alternativ: Feature entfernen oder hier auf gefilterten Source zeigen.
  environment.etc."nixos-original".source = ../..;
}
