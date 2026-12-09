{ lib }:
# Image-relevanter Source für NixOS/disko-Eval.
# Allowlist: nur Pfade, die in die NixOS-Image-Auswertung eingehen.
# Nicht-image-relevante Repo-Änderungen (checks, docs, vbox, .git, ...) lösen
# keinen Rebuild von nixos-system/disko-image/e2e-image aus.
let
  allowed = [ "dualboot" "modules" "nix" ];
in
lib.cleanSourceWith {
  src = ../.;
  filter = path: _type:
    let
      rel = lib.removePrefix (toString ../. + "/") (toString path);
      top = lib.head (lib.splitString "/" rel);
    in
      (rel == "" || builtins.elem top allowed)
      && rel != "nix/image-source.nix";
}
