{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    disko = {
      url = "github:nix-community/disko/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, disko }:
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
  in
  {
    ## The dualboot nixos host (bare metal nix or dualboot into the same machine on top of genode)
    nixosConfigurations."nixos-and-genode" = nixosAndGenode;
    packages.${system}.e2e-image = e2eImage;
    checks.${system} = e2eChecks;
  };
}
