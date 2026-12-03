{
  description = "Evan's Nix System Configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    darwin = {
      url = "github:LnL7/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rex's flake: prebuilt CLI plus a home-manager module. Preview
    # channel, to match the Rex app's update channel.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    llm-agents.url = "github:numtide/llm-agents.nix";
    neovim-nightly = {
      url = "github:nix-community/neovim-nightly-overlay";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    mini-nvim = {
      url = "github:nvim-mini/mini.nvim";
      flake = false;
    };
  };
  outputs =
    { nixpkgs, ... }@inputs:
    let
      overlaySet = import ./overlays.nix { inherit inputs; };
      overlays = builtins.attrValues overlaySet;

      mkSystem = import ./lib/mksystem.nix { inherit overlays nixpkgs inputs; };

      forAllSystems = nixpkgs.lib.genAttrs [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];

      # Boot media, not machines: each one only installs a machine.
      vmInstaller = nixpkgs.lib.nixosSystem { modules = [ ./machines/vm-installer.nix ]; };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system}.extend overlaySet.local-packages;
        in
        {
          inherit (pkgs) jjc wt;
        }
        # Installer ISO for nixosConfigurations.vm. Build on aarch64-linux
        # (see README): nix build .#vm-installer-iso
        // nixpkgs.lib.optionalAttrs (system == "aarch64-linux") {
          vm-installer-iso = vmInstaller.config.system.build.isoImage;
        }
      );

      # `nix fmt`: same nixfmt settings as `jj fix` (see jujutsu.nix)
      formatter = forAllSystems (
        system:
        nixpkgs.legacyPackages.${system}.nixfmt-tree.override {
          settings.formatter.nixfmt.options = [ "--strict" ];
        }
      );

      nixosConfigurations.wsl = mkSystem "wsl" {
        system = "x86_64-linux";
        user = "evantravers";
        wsl = true;
      };

      nixosConfigurations.droplet = mkSystem "droplet" {
        system = "x86_64-linux";
        user = "evantravers";
      };

      # Desktop (niri + quickshell) in a VMware Fusion VM on the Mac
      nixosConfigurations.vm = mkSystem "vm" {
        system = "aarch64-linux";
        user = "evantravers";
      };

      darwinConfigurations.Theseus = mkSystem "macbook-pro" {
        system = "aarch64-darwin";
        user = "evantravers";
        darwin = true;
      };
    };
}
