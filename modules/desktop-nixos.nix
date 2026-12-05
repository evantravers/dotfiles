# Wayland desktop: niri (compositor) + quickshell (bar/widgets).
#
# Hardware-free on purpose, so the Fusion VM and a future real desktop can
# both import it.
{ pkgs, ... }: {
  # Sets up the niri session, xdg portals, polkit and a keyring.
  programs.niri.enable = true;

  # Log in on the console with tuigreet, which then starts niri.
  services.greetd = {
    enable = true;
    settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd niri-session";
  };

  # niri turns on services.graphical-desktop, which already enables
  # graphics, pipewire (with ALSA and Pulse) and the default fonts
  # (including emoji). rtkit is the one piece it leaves off.
  security.rtkit.enable = true;

  # Wired or Wi-Fi, managed from the desktop
  networking.networkmanager.enable = true;
  users.users.evantravers.extraGroups = [ "networkmanager" ];

  # niri and quickshell config (home-manager)
  home-manager.users.evantravers.imports = [ ../users/evantravers/desktop.nix ];

  # Holds the light/dark setting that zenbones-toggle flips (desktop.nix)
  programs.dconf.enable = true;

  # 1Password app and CLI; the polkit owner lets the CLI and SSH agent
  # unlock through the app.
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = [ "evantravers" ];
  };

  environment.systemPackages = with pkgs; [
    ghostty
    fuzzel
    wl-clipboard

    firefox
    obsidian

    # Discord has no ARM Linux build; vesktop is a Discord client that does.
    # Slack and Zoom have no ARM Linux build either: use them in Firefox.
    signal-desktop
    telegram-desktop
    vesktop
  ];

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    noto-fonts
  ];
}
