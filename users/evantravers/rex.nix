{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # Rex's own flake: its home-manager module installs the CLI, the
  # xterm-rex terminfo entry, the ssh TERM guard, and init.lua.
  rexPackage = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;

  # On macOS the Rex app runs the server and updates itself, so the CLI
  # must come from the app bundle to match it. Inside rex, REX_BIN_DIR
  # points at the binary for the running server; elsewhere, fall back
  # to the installed copy.
  rex-shim = pkgs.writeShellScriptBin "rex" ''
    dir="''${REX_BIN_DIR:-$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS}"
    exec "$dir/rex" "$@"
  '';

  # The module reads terminfo and the ssh guard from `package`'s share/,
  # so on macOS pair the shim's bin/ with the flake's share/. On Linux
  # there's no app to match, so use the flake's binary as-is.
  rex-cli =
    if pkgs.stdenv.hostPlatform.isDarwin then
      pkgs.symlinkJoin {
        name = "rex-${rexPackage.version}";
        paths = [ rex-shim ];
        postBuild = "ln -s ${rexPackage}/share $out/share";
      }
    else
      rexPackage;

  # wt — worktree + agent launcher for rex; see pkgs/wt/main.go. init.lua's
  # New Agent…, Remove Worktree… and Switch Session… actions ask in the
  # command palette (rex.ui) and run wt for the repo work.
  wt = pkgs.wt.overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs or [ ] ++ [ pkgs.makeWrapper ];
    postInstall = ''
      # Panes run wt __agent through WT_SELF, so they get this PATH too.
      # rex defaults panes to the macOS account shell (zsh); wt makes
      # this fish the panes' shell (overridable via WT_SHELL).
      wrapProgram $out/bin/wt \
        --set-default WT_SELF $out/bin/wt \
        --prefix PATH : ${
          lib.makeBinPath (
            with pkgs;
            [
              rex-cli
              git
              jujutsu
              devenv
              llm-agents.pi
              config.programs.fish.package
            ]
          )
        }
    '';
  });
in
{
  imports = [ inputs.rex.homeManagerModules.default ];

  config = lib.mkIf config.programs.rex.enable {
    programs.rex = {
      package = rex-cli;
      # rex reads this on `rex config reload`; it doesn't watch the file
      config = ./.config/rex/init.lua;
    };

    home.packages = [ wt ];
  };
}
