{ pkgs, image }:
let
  mkQemuTest = import ./lib/mk-qemu-test.nix { inherit pkgs image; };
in {
  e2e-bios-linux = mkQemuTest { name = "bios-linux"; kind = "linux"; firmware = "bios"; grubDowns = 4; timeout = 120; expectedGrub = "NixOS - Default"; };
  e2e-bios-genode-native = mkQemuTest { name = "bios-genode-native"; kind = "genode"; firmware = "bios"; grubDowns = 0; timeout = 120; genodeTimeout = 60; expectedGrub = "Genode (native, GENODE label)"; };
  e2e-bios-genode-latest = mkQemuTest { name = "bios-genode-latest"; kind = "genode"; firmware = "bios"; grubDowns = 1; timeout = 120; genodeTimeout = 60; expectedGrub = "Genode (26.04 - latest, ESP)"; };
  e2e-bios-genode-loopback = mkQemuTest { name = "bios-genode-loopback"; kind = "genode"; firmware = "bios"; grubDowns = 2; timeout = 120; genodeTimeout = 60; expectedGrub = "Genode (26.04 - loopback img)"; };
  e2e-bios-genode-legacy = mkQemuTest { name = "bios-genode-legacy"; kind = "genode"; firmware = "bios"; grubDowns = 3; timeout = 120; genodeTimeout = 60; expectedGrub = "Genode (legacy-extracted, hd0,gpt3)"; };
  e2e-efi-linux = mkQemuTest { name = "efi-linux"; kind = "linux"; firmware = "efi"; grubDowns = 4; timeout = 150; expectedGrub = "NixOS - Default"; };
  e2e-efi-genode-loopback = mkQemuTest { name = "efi-genode-loopback"; kind = "genode"; firmware = "efi"; grubDowns = 2; timeout = 150; genodeTimeout = 60; expectedGrub = "Genode (26.04 - loopback img)"; };
}
