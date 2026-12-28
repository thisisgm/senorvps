# Our own packages, all below `pkgs.vps`. They never replace a package of nixpkgs: that would rebuild everything that uses it.
pkgs:
let
  inherit (pkgs) lib callPackage;
  newest = lib.importJSON ./newest.json;
  # An official program, copied as its maker built it
  programs = lib.mapAttrs (name: file: callPackage ./newest.nix { inherit name file; }) (
    removeAttrs newest [ "bun" ]
  );
in
programs
// {
  blood = callPackage ./blood.nix { };
  screens = callPackage ./screens.nix { };
  agent-browser = callPackage ./agent-browser.nix { };
  # These need more than a copied program, so they are the Nix packages with the newest version put in
  bun = pkgs.bun.overrideAttrs {
    inherit (newest.bun) version;
    src = pkgs.fetchurl { inherit (newest.bun) url sha256; };
  };
  git = pkgs.git.overrideAttrs (
    final: _: {
      version = "2.98.0";
      doInstallCheck = false;
      src = pkgs.fetchurl {
        url = "mirror://kernel/software/scm/git/git-${final.version}.tar.xz";
        hash = "sha256-5H2KJ7CTp/HDu33QsRr5qfGHsUtiNJAz9F5+PHrRVyU=";
      };
    }
  );
  # Nixpkgs builds GCC without profile data, so compiling took 40% longer than on Ubuntu. This is its own switch for the tuned build.
  # Only the agent's compiler: packages keep the usual one, and servers get this one ready made with the release.
  gcc = pkgs.wrapNonDeterministicGcc pkgs.stdenv pkgs.gcc;
  # Only for agents, because parts of Nix expect Bash behind /bin/sh. `sh` is dash, as on Ubuntu: it starts in less than half the time of Bash, and scripts behave as their writers tested them
  sh =
    pkgs.runCommandLocal "sh-dash"
      {
        meta.priority = -10;
      }
      "mkdir -p $out/bin; ln -s ${lib.getExe pkgs.dash} $out/bin/sh; ln -s ${lib.getExe pkgs.dash} $out/bin/dash";
  # The usual coreutils load OpenSSL at each start, which costs 1.4 ms per command. Only the checksum programs are faster with it.
  coreutils =
    pkgs.runCommandLocal "coreutils-quick"
      {
        meta.priority = -10;
      }
      "mkdir -p $out/bin; for f in ${pkgs.coreutils}/bin/*; do case $f in *sum) ;; *) ln -s $f $out/bin/ ;; esac; done";
}
