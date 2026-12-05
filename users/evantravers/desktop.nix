# Wayland desktop config: niri + quickshell. Imported by modules/desktop.nix,
# so only desktop machines get it.
{ config, pkgs, ... }:
let
  # Flip between zenbones light and dark. ghostty (through the portal) and
  # the Quickshell bar (Theme.qml) both follow this key.
  zenbones-toggle = pkgs.writeShellApplication {
    name = "zenbones-toggle";
    runtimeInputs = [ pkgs.dconf ];
    text = ''
      key=/org/gnome/desktop/interface/color-scheme
      if [ "$(dconf read "$key")" = "'prefer-dark'" ]; then
        dconf write "$key" "'prefer-light'"
      else
        dconf write "$key" "'prefer-dark'"
      fi
    '';
  };
  # 1Password's SSH agent socket on Linux
  agentSock = "${config.home.homeDirectory}/.1password/agent.sock";
in
{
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
      binds."Mod+Shift+T" = {
        _props.hotkey-overlay-title = "Toggle light/dark";
        spawn = [ "zenbones-toggle" ];
      };
    };
  };

  # quickshell runs as a user service once niri starts. The QML is copied
  # into the store, so bar changes need a rebuild.
  programs.quickshell = {
    enable = true;
    systemd.enable = true;
    configs.zenbones = ./.config/quickshell;
    activeConfig = "zenbones";
  };

  # Restart the bar when its QML changes; the service file alone doesn't.
  systemd.user.services.quickshell.Unit.X-Restart-Triggers = [ "${./.config/quickshell}" ];

  home.packages = [ zenbones-toggle ];

  programs.ssh.settings."*".IdentityAgent = agentSock;
  home.sessionVariables.SSH_AUTH_SOCK = agentSock;
}
