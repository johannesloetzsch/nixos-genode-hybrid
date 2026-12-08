{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, disko, nixos-generators }:
  let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    vbox = import ./vbox pkgs;
    diskoImagesScript = self.nixosConfigurations."nixos-and-genode".config.system.build.diskoImagesScript;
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
    mkQemuTest = import ./checks/e2e/lib/mk-qemu-test.nix {
      inherit pkgs;
      image = "${e2eImage}/main.raw";
    };
  in
  {

    ## The dualboot nixos host (bare metal nix or dualboot into the same machine on top of genode)
    nixosConfigurations."nixos-and-genode" = nixpkgs.legacyPackages.${system}.nixos [
      disko.nixosModules.disko ./dualboot/disko.nix
      ./dualboot/configuration.nix
    ];


    ## VMs

#    nixosModules."test".imports = [
#      nixos-generators.nixosModules.all-formats
#      { virtualisation.diskSize = 20*1024; }
#      ./nix/vm/test/configuration.nix
#    ];
#    nixosConfigurations."test" = nixpkgs.legacyPackages.${system}.nixos [self.nixosModules."test"];
#
#    nixosModules."system-shell".imports = [
#      nixos-generators.nixosModules.all-formats
#      { virtualisation.diskSize = 20*1024; }
#      ./nix/vm/system-shell/configuration.nix
#    ];
#    nixosConfigurations."system-shell" = nixpkgs.legacyPackages.${system}.nixos [self.nixosModules."system-shell"];


#    packages.${system} = {
#      vm_test = vbox self.nixosConfigurations."test".config;
#      vm_system-shell = vbox self.nixosConfigurations."system-shell".config;
#    };

    checks.${system} = {
      e2e-bios-linux = mkQemuTest { name = "bios-linux"; kind = "linux"; firmware = "bios"; grubDowns = 4; timeout = 120; };
      e2e-bios-genode-native = mkQemuTest { name = "bios-genode-native"; kind = "genode"; firmware = "bios"; grubDowns = 0; timeout = 120; };
      e2e-bios-genode-latest = mkQemuTest { name = "bios-genode-latest"; kind = "genode"; firmware = "bios"; grubDowns = 1; timeout = 120; };
      e2e-bios-genode-loopback = mkQemuTest { name = "bios-genode-loopback"; kind = "genode"; firmware = "bios"; grubDowns = 2; timeout = 120; };
      e2e-bios-genode-legacy = mkQemuTest { name = "bios-genode-legacy"; kind = "genode"; firmware = "bios"; grubDowns = 3; timeout = 120; };
      e2e-efi-linux = mkQemuTest { name = "efi-linux"; kind = "linux"; firmware = "efi"; grubDowns = 4; timeout = 150; };
      e2e-efi-genode-loopback = mkQemuTest { name = "efi-genode-loopback"; kind = "genode"; firmware = "efi"; grubDowns = 2; timeout = 150; };
    };

  };
}
