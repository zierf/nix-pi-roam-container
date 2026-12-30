{
  description = "Pi coding agent CLI and Pi Roam server, packaged for Nix and runnable in a native NixOS container";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    # pin release tag so the CLI and the pi-roam package stay on the same version.
    pi = {
      url = "github:earendil-works/pi/v1.12.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      pi,
      ...
    }:
    let
      # The upstream Pi CLI also builds on Darwin, but the pi-roam build is unverified there.
      # (Darwin support is future work.)
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      # format the Nix sources
      #   nix fmt -- <files/folder>              (reformat in place)
      #   nix fmt -- --fail-on-change <files>    (check only, non-zero exit on changes)
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          # Re-export the official Pi CLI from the pinned upstream flake.
          pi = pi.packages.${system}.pi;
          # Pi Roam server, built purely from npm with buildNpmPackage.
          pi-roam = pkgs.callPackage ./packages/pi-roam.nix { };
        }
      );

      # The container itself (with the Roam service inside) is provided by the
      # NixOS module in ./modules, not as an app.
      apps = forAllSystems (system: {
        pi = pi.apps.${system}.pi;
        pi-roam = {
          type = "app";
          program = "${self.packages.${system}.pi-roam}/bin/pi-roam";
          meta.description = "Pi Roam server (web UI)";
          meta.diff = ".#packages.${system}.pi-roam";
        };
      });

      # NixOS module that defines the `pi` systemd-nspawn container.
      nixosModules.default = import ./modules;
    };
}
