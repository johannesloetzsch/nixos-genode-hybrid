# nixos-genode-hybrid

Goal: declarative image that boots Linux and Genode/Sculpt (QEMU + USB stick). Two image variants: mkLibreToy (target) and disko (reference).

## mkLibreToy image

Independent of disko (no disko dependency). BIOS Linux (initrd) + Genode native entry.

### Build

```sh
nix build --no-link --print-out-paths --no-write-lock-file \
  .#mklibretoy-e2e-bios-linux-image
# => /nix/store/...-nixos-genode-hybrid-mklibretoy-bios-linux-0.0.1
# image: <out>/nixos-genode-hybrid-mklibretoy-bios-linux.img
```

### QEMU (KVM)

```sh
img="$(nix build --no-link --print-out-paths --no-write-lock-file \
  .#mklibretoy-e2e-bios-linux-image)/nixos-genode-hybrid-mklibretoy-bios-linux.img"
qemu=/nix/store/c1qqfhwjfxrg1cr7cngz02f5a5bz1f7z-qemu-11.1.2/bin/qemu-system-x86_64

# BIOS (KVM, SDL + serial)
$qemu -enable-kvm -m 1024 -machine q35 -cpu host \
  -drive format=raw,file="$img" -snapshot \
  -serial stdio -display sdl -vga std \
  -netdev user,id=net0 -device e1000,netdev=net0
```

### Check

```sh
# BIOS Linux initrd (mkLibreToy)
nix build --no-link -L --no-write-lock-file \
  .#checks.x86_64-linux.e2e-mklibretoy-bios-linux-initrd
```

## disko image

Reference: nixpkgs GRUB, BIOS+EFI hybrid, built via disko.

### Build

```sh
nix build --print-out-paths \
  .#nixosConfigurations.nixos-and-genode.config.system.build.diskoImagesScript \
  -o diskoImagesScript

./diskoImagesScript --build-memory 2048
# => ./main.raw
```

### QEMU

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

### Checks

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
