{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.workmux;
  yaml' = pkgs.formats.yaml { };

  # Generate key table bindings
  mkTableBind =
    key: bind:
    "bind-key -T workmux ${lib.replaceStrings [ ";" ] [ "\\;" ] key} run-shell \"${bind.command}\"";

  # which-key style "clue" window: render the keybindings as an
  # interactive display-menu. Letter keys run the command directly from
  # the popup; "T" drops into the raw key table for chained commands
  # (e.g. repeating n/p through the sidebar).
  escMenu = lib.replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ];
  menuItem =
    key: bind: "\"${escMenu bind.label}\" ${key} \"run-shell \\\"${escMenu bind.command}\\\"\"";
  menuBind =
    "bind-key ${cfg.tmux.enterKey} display-menu -T \" workmux \" "
    + lib.concatStringsSep " " (lib.mapAttrsToList menuItem cfg.tmux.keybindings);

  tmuxConfig = lib.concatStringsSep "\n" (
    [ "# Workmux key table" ]
    ++ (lib.mapAttrsToList mkTableBind cfg.tmux.keybindings)
    ++ [
      ""
      "# Enter workmux mode"
      (if cfg.tmux.menu then menuBind else "bind-key ${cfg.tmux.enterKey} switch-client -T workmux")
    ]
  );

  # Agents that can run inside a project's devenv. Each gets a workmux
  # profile "<agent>-devenv" that a project opts into with
  # `agent: <agent>-devenv` in its .workmux.yaml. workmux starts the agent
  # before the pane's shell hook loads devenv, so the profile loads it
  # itself with plain `devenv shell`, which uses the worktree's checked-out
  # devenv.nix.
  devenvAgents = [
    "pi"
    "claude"
    "agy"
  ];
  devenvProfiles = lib.listToAttrs (
    map (type: {
      name = "${type}-devenv";
      value = {
        # `type` keeps workmux's prompt handling for the real agent;
        # the prompt is appended after args
        inherit type;
        command = "devenv";
        args = [
          "shell"
          "--"
          type
        ];
      };
    }) devenvAgents
  );

in
{
  options.programs.workmux = {
    enable = lib.mkEnableOption "workmux - parallel development in tmux with git worktrees";

    package = lib.mkPackageOption pkgs "workmux" { };

    settings = lib.mkOption {
      description = ''
        Configuration written to {file}`~/.config/workmux/config.yaml`.
        See <https://workmux.raine.dev/guide/configuration> for all options.
      '';
      type = lib.types.submodule { freeformType = yaml'.type; };
      default = { };
      example = lib.literalExpression ''
        {
          nerdfont = true;
          merge_strategy = "rebase";
          agent = "claude";
          panes = [
            { command = "<agent>"; focus = true; }
            { split = "horizontal"; }
          ];
        }
      '';
    };

    shellAliases = lib.mkOption {
      description = "Shell aliases for workmux.";
      type = lib.types.attrsOf lib.types.str;
      default = {
        wm = "workmux";
      };
    };

    tmux = {
      enterKey = lib.mkOption {
        description = "Key to enter workmux mode (with prefix).";
        type = lib.types.str;
        default = "C-w";
      };

      menu = lib.mkOption {
        description = ''
          Show an interactive hint menu (tmux display-menu) listing all
          workmux commands when pressing enterKey, instead of silently
          entering the key table. Letter keys run the command directly;
          "T" enters the raw key table for chained commands.
        '';
        type = lib.types.bool;
        default = true;
      };

      keybindings = lib.mkOption {
        description = ''
          Keybindings active in workmux mode (no prefix needed). Each value
          is either a command string or { command, label }. The label is
          shown in the hint menu; it defaults to the command.
        '';
        type = lib.types.attrsOf (
          lib.types.coercedTo lib.types.str (command: { inherit command; }) (
            lib.types.submodule (
              { config, ... }: {
                options = {
                  command = lib.mkOption {
                    description = "Shell command to run.";
                    type = lib.types.str;
                  };
                  label = lib.mkOption {
                    description = "Label shown in the hint menu.";
                    type = lib.types.str;
                    default = config.command;
                  };
                };
              }
            )
          )
        );
        default = {
          "s" = {
            command = "workmux sidebar";
            label = "Toggle sidebar";
          };
          # Same as rex's New Agent: write the prompt in $EDITOR, and
          # workmux names the branch and starts the agent in a new
          # session. -EE keeps the popup open if workmux fails.
          "a" = {
            command = "tmux display-popup -EE -w 80% -h 80% -d '#{pane_current_path}' workmux add --session -b -A -e";
            label = "New agent";
          };
          "d" = {
            command = "tmux display-popup -E -w 80% -h 80% workmux dashboard";
            label = "Dashboard";
          };
          "n" = {
            command = "workmux sidebar next";
            label = "Next agent";
          };
          "p" = {
            command = "workmux sidebar prev";
            label = "Previous agent";
          };
          "l" = {
            command = "workmux last-done";
            label = "Last finished agent";
          };
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Profiles for projects that run their agent in devenv
    programs.workmux.settings.agents = devenvProfiles;

    home.packages = [ cfg.package ];

    xdg.configFile."workmux/config.yaml" = lib.mkIf (cfg.settings != { }) {
      source = yaml'.generate "workmux-config" cfg.settings;
    };

    programs.fish.shellAliases = cfg.shellAliases;

    programs.tmux.extraConfig = lib.mkIf config.programs.tmux.enable tmuxConfig;

    programs.pi = {
      skills = lib.genAttrs [ "coordinator" "merge" "open-pr" "rebase" "workmux" "worktree" ] (
        name: "${cfg.package}/share/skills/workmux/${name}"
      );

      extensions."workmux-status.ts" = ./.config/pi/agent/extensions/workmux-status.ts;
    };
  };
}
