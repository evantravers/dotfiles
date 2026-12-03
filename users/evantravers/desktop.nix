# Wayland desktop config: niri + quickshell. Imported by modules/desktop.nix,
# so only desktop machines get it.
{ config, ... }: {
  # Checked with `niri validate` at build time, so a bad config fails the
  # rebuild instead of the session.
  wayland.windowManager.niri = {
    enable = true;
    # Start from niri's default config; `settings` adds to or overrides it.
    enableDefaultConfig = true;
    settings = {
      prefer-no-csd = { };
      binds."Mod+T" = {
        _props.hotkey-overlay-title = "Open a Terminal: ghostty";
        spawn = [ "ghostty" ];
      };
    };
  };

  # quickshell runs as a user service once niri starts.
  programs.quickshell = {
    enable = true;
    systemd.enable = true;
  };

  # QML links straight to the checkout: quickshell reloads on save, no
  # rebuild needed. Restart it with `systemctl --user restart quickshell`.
  xdg.configFile."quickshell".source =
    config.lib.file.mkOutOfStoreSymlink "${config.programs.nh.flake}/users/evantravers/.config/quickshell";
}
