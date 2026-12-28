{
  description = "SenorVPS: a declared server for coding agents";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    preservation.url = "github:nix-community/preservation";
    # The settings of one server. Each server puts its own file here: --override-input settings path:/persist/vps/server.toml
    settings = {
      url = "path:./server.toml";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      preservation,
      settings,
    }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = import nixpkgs {
        inherit system;
        config = { };
        overlays = [ self.overlays.default ];
      };
      server =
        extra:
        lib.nixosSystem {
          modules = [
            self.nixosModules.default
            {
              nixpkgs.hostPlatform = system;
              vps = fromTOML (builtins.readFile settings);
            }
          ]
          ++ extra;
        };
    in
    {
      overlays.default = final: _: { vps = import ./os/pkgs final; };
      nixosModules.default = {
        imports = [
          preservation.nixosModules.default
          ./os/options.nix
          ./os/system.nix
          ./os/agents.nix
          ./os/care.nix
        ];
        nixpkgs.overlays = [ self.overlays.default ];
        environment.etc."vps/source".source = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [
            ./flake.nix
            ./flake.lock
            ./server.toml
            ./os
          ];
        };
        system.extraDependencies = [
          nixpkgs.outPath
          preservation.outPath
        ]; # updates must not depend on GitHub answering
        system.configurationRevision = self.rev or self.dirtyRev or null;
        vps.release = import ./os/release.nix;
      };
      nixosConfigurations = {
        server = server [ ];
        container = server [ ./os/container.nix ];
      };
      packages.${system} = lib.filterAttrs (_: lib.isDerivation) pkgs.vps;
      checks.${system} = import ./os/checks.nix { inherit self pkgs; };
      formatter.${system} = pkgs.nixfmt-tree;
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          nixfmt-tree
          shellcheck
          shfmt
          jq
          python3
        ];
      };
    };
}
