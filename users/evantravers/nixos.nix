{ lib, pkgs, ... }: {
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  system.stateVersion = lib.mkDefault "24.11";

  # Since we're using fish as our shell
  programs.fish.enable = true;
  users.defaultUserShell = pkgs.fish;

  # Skip building the NixOS manual and `nixos-help`
  documentation.nixos.enable = false;

  time.timeZone = "America/Chicago";

  users.users.evantravers = {
    isNormalUser = true;
    home = "/home/evantravers";
    # extraGroups = [ "docker" "lxd" "wheel" ];
    shell = pkgs.fish;
  };
}
