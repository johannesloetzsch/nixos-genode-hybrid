# nixos-genode-hybrid (diskoimage bisect)

Goal: build a declarative disko image (nixpkgs GRUB, BIOS+EFI hybrid) that boots Linux and Genode/Sculpt (QEMU + USB stick).

## Build (disko image)

```sh
nix build --print-out-paths \
  .#nixosConfigurations.nixos-and-genode.config.system.build.diskoImagesScript \
  -o diskoImagesScript

./diskoImagesScript --build-memory 2048
# => ./main.raw
```

## QEMU

```sh
# BIOS (SeaBIOS) — serial log + SDL window
qemu-system-x86_64 \
  -display sdl -accel kvm -cpu host -machine q35 -m 1024 \
  -serial file:./serial.log \
  -netdev user,id=net0 -device e1000,netdev=net0 \
  -drive format=raw,file=./main.raw
```

```sh
# OVMF (EFI firmware) via nix, then rw copy for VARS
OVMF=$(nix build --no-link --print-out-paths nixpkgs#OVMF.fd)
cp "$OVMF/FV/OVMF_VARS.fd" ./OVMF_VARS.fd
chmod +w ./OVMF_VARS.fd

# EFI (OVMF) — serial log + SDL window
qemu-system-x86_64 \
  -display sdl -accel kvm -cpu host -machine q35 -m 1024 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF/FV/OVMF_CODE.fd" \
  -drive if=pflash,format=raw,file=./OVMF_VARS.fd \
  -serial file:./serial-efi.log \
  -netdev user,id=net0 -device e1000,netdev=net0 \
  -drive format=raw,file=./main.raw
```

## Checks

```sh
# BIOS Genode checks — delete and rebuild (green)
nix store delete \
  $(nix build --print-out-paths --no-link \
    .#checks.x86_64-linux.e2e-bios-genode-native \
    .#checks.x86_64-linux.e2e-bios-genode-latest \
    .#checks.x86_64-linux.e2e-bios-genode-loopback \
    .#checks.x86_64-linux.e2e-bios-genode-legacy)

nix build -L --no-link \
  .#checks.x86_64-linux.e2e-bios-genode-native \
  .#checks.x86_64-linux.e2e-bios-genode-latest \
  .#checks.x86_64-linux.e2e-bios-genode-loopback \
  .#checks.x86_64-linux.e2e-bios-genode-legacy


# complete flake check (e2e-efi-genode-loopback is broken -> FAILED)
nix flake check --keep-going -L
```
