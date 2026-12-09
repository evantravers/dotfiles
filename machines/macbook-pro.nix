{ pkgs, ... }: {
  # List packages installed in system profile. To search by name, run:
  # $ nix-env -qaP | grep wget
  environment.systemPackages = [ pkgs.home-manager ];

  # Auto upgrade nix package and the daemon service.
  nix.enable = false;

  # zsh and fish are enabled in users/evantravers/darwin.nix
  programs.gnupg.agent.enable = true;

  # Used for backwards compatibility, please read the changelog before changing.
  # $ darwin-rebuild changelog
  system.stateVersion = 5;
}
