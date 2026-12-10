{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    disko = {
      url = "github:nix-community/disko/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # WIP local source for mkLibreToy image builder (decision 2026-12-09: local source,
    # no LibreToy changes until green here; pin/clean up after).
    # Local dev: relative to this fork (.tmp/forks/nixos-genode-hybrid -> LibreToy root).
    # TODO: switch to GitHub URL once LibreToy is cleaned up and committed.
    libretoy.url = "git+file:../../..";
    libretoy.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, disko, libretoy }:
  let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    imageSrc = import ./nix/image-source.nix { inherit (pkgs) lib; };
    nixosAndGenode = nixpkgs.legacyPackages.${system}.nixos [
      disko.nixosModules.disko (imageSrc + "/dualboot/disko.nix")
      (imageSrc + "/dualboot/configuration.nix")
    ];
    diskoImagesScript = nixosAndGenode.config.system.build.diskoImagesScript;
    e2eImage = pkgs.runCommand "nixos-genode-hybrid-e2e-image" {
      requiredSystemFeatures = [ "kvm" ];
      nativeBuildInputs = [ pkgs.qemu_kvm pkgs.util-linux pkgs.e2fsprogs pkgs.mtools pkgs.coreutils pkgs.jq ];
    } ''
      mkdir -p $out
      work=$(mktemp -d)
      cd "$work"
      ${diskoImagesScript} --build-memory 2048
      cp main.raw $out/main.raw
    '';
    e2eChecks = import ./checks/e2e { inherit pkgs; image = "${e2eImage}/main.raw"; };

    mkLibreToyImage = libretoy.lib.mkLibreToyImage;
    mkInitrd = libretoy.lib.mkInitrd;
    mklibretoyE2eBiosLinuxImage = import ./nix/mklibretoy-e2e-image.nix {
      inherit pkgs mkLibreToyImage mkInitrd nixpkgs;
    };
    mklibretoyChecks = {
      e2e-mklibretoy-bios-linux-initrd = import ./checks/e2e/lib/mk-qemu-test.nix {
        inherit pkgs;
        image = "${mklibretoyE2eBiosLinuxImage}/nixos-genode-hybrid-mklibretoy-bios-linux.img";
      } {
        name = "mklibretoy-bios-linux-initrd";
        kind = "linux-initrd";
        firmware = "bios";
        grubDowns = 0;
        timeout = 120;
        expectedGrub = "NixOS (mkLibreToy, initrd)";
      };

      e2e-mklibretoy-bios-linux-initrd-shell = import ./checks/e2e/lib/mk-qemu-test.nix {
        inherit pkgs;
        image = "${mklibretoyE2eBiosLinuxImage}/nixos-genode-hybrid-mklibretoy-bios-linux.img";
      } {
        name = "mklibretoy-bios-linux-initrd-shell";
        kind = "linux-initrd-shell";
        firmware = "bios";
        grubDowns = 0;
        timeout = 120;
        expectedGrub = "NixOS (mkLibreToy, initrd)";
      };

      e2e-mklibretoy-bios-genode-native = import ./checks/e2e/lib/mk-qemu-test.nix {
        inherit pkgs;
        image = "${mklibretoyE2eBiosLinuxImage}/nixos-genode-hybrid-mklibretoy-bios-linux.img";
      } {
        name = "mklibretoy-bios-genode-native";
        kind = "genode";
        firmware = "bios";
        grubDowns = 1;
        timeout = 120;
        genodeTimeout = 60;
        expectedGrub = "Genode (native, GENODE label)";
      };
    };
  in
  {
    ## The dualboot nixos host (bare metal nix or dualboot into the same machine on top of genode)
    nixosConfigurations."nixos-and-genode" = nixosAndGenode;
    packages.${system} = {
      e2e-image = e2eImage;
      mklibretoy-e2e-bios-linux-image = mklibretoyE2eBiosLinuxImage;
    };
    checks.${system} = e2eChecks // mklibretoyChecks;
  };
}
