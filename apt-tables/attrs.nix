# attribute <tab> output=path ... for each name in the index, from the release that servers run
{ nixpkgs, names }:
let
  pkgs = import nixpkgs {
    system = "x86_64-linux";
    config = {
      allowAliases = true;
      allowUnfree = false;
    };
    overlays = [ ];
  };
  lib = pkgs.lib;
  one =
    n:
    let
      r = builtins.tryEval (
        let
          p = lib.attrByPath (lib.splitString "." n) null pkgs;
        in
        if lib.isDerivation p && p.meta.available or true then
          builtins.seq p.outPath (
            n
            + "\t"
            + lib.concatMapStringsSep " " (
              o: "${o}=${builtins.unsafeDiscardStringContext p.${o}.outPath}"
            ) p.outputs
          )
        else
          null
      );
    in
    if r.success then r.value else null;
in
lib.concatStringsSep "\n" (
  lib.filter (x: x != null) (
    map one (lib.filter (x: x != "") (lib.splitString "\n" (builtins.readFile names)))
  )
)
+ "\n"
