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

  environment.systemPackages = with pkgs; [
    ghostty
    fuzzel
    wl-clipboard
  ];

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    noto-fonts
  ];
}
