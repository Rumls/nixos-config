{
  description = "rumls-nixos system configuration";

  inputs = {
    # Stable base system (matches system.stateVersion = 26.05)
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Unstable, used only for fast-moving tools (Claude Code) via pkgs.unstable.*
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rusty Path of Building source, pinned to a GitHub release tag.
    # PoB itself updates from the in-app update button. Only change this tag if
    # that button says a newer Rusty PoB is required.
    rusty-pob = {
      url = "github:meehl/rusty-path-of-building/v0.3.7";
      flake = false;
    };

    # LazyPoe2 (PoE2 crafting/price overlay), the release its Linux port (./lazypoe2/linux.patch)
    # applies to. A newer tag needs a new patch too: see ./lazypoe2/README.md.
    lazypoe2-src = {
      url = "github:andyanthoine/LazyPoe2/v0.3.31";
      flake = false;
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, rusty-pob, lazypoe2-src, ... }: {
    # The name must match networking.hostName so plain `nixos-rebuild switch` finds it
    nixosConfigurations."rumls-nixos" = nixpkgs.lib.nixosSystem {
      modules = [
        # Expose unstable packages as pkgs.unstable.<name>
        {
          nixpkgs.overlays = [
            (final: prev: {
              unstable = import nixpkgs-unstable {
                system = prev.stdenv.hostPlatform.system;
                config.allowUnfree = true;
              };
            })

            # Rusty PoB built from the pinned GitHub release instead of nixpkgs'
            # older one. Reuses unstable's recipe (same deps as 0.3.x); version
            # and Cargo deps come from the release itself, so no hashes to bump.
            (final: prev: {
              rusty-path-of-building =
                final.unstable.rusty-path-of-building.overrideAttrs (old: {
                  version = (builtins.fromTOML (builtins.readFile "${rusty-pob}/Cargo.toml")).package.version;
                  src = rusty-pob;
                  cargoDeps = final.unstable.rustPlatform.importCargoLock {
                    lockFile = "${rusty-pob}/Cargo.lock";
                    allowBuiltinFetchGit = true; # luautf8-rs is a git dependency
                  };
                });
            })

            # LazyPoe2: the Windows app with its Linux port (see ./lazypoe2/README.md)
            (final: prev: {
              lazypoe2 = final.callPackage ./lazypoe2/package.nix {
                src = lazypoe2-src;
                patches = [ ./lazypoe2/linux.patch ];
              };
            })
          ];
        }

        ./lazypoe2/module.nix

        ./configuration.nix

        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          # Existing dotfiles (e.g. an auto-generated ~/.zshrc) get renamed instead of failing the build
          home-manager.backupFileExtension = "hm-backup";
          home-manager.users.rumls = import ./home.nix;
        }
      ];
    };
  };
}
