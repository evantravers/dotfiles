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

  # Replicate a devenv 2.2+ out-of-tree binding (`devenv allow --from ...`)
  # from the main checkout into a new worktree. Bindings live in
  # ~/.local/share/devenv/allowed keyed by absolute project path, so a
  # worktree (a different path) has no environment without this.
  rebind = pkgs.writeShellApplication {
    name = "workmux-devenv-rebind";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      allowed="''${XDG_DATA_HOME:-$HOME/.local/share}/devenv/allowed"
      root="''${WM_PROJECT_ROOT:?}"

      [ -f "$allowed" ] || exit 0
      command -v devenv >/dev/null || exit 0

      # Latest entry for the main checkout wins, whether it's a plain
      # auto-activation trust or an out-of-tree (--from) binding
      entry=$(jq -c --arg root "$root" 'select(.path == $root)' "$allowed" | tail -n1)
      [ -n "$entry" ] || exit 0

      from=$(jq -r '.from // empty' <<<"$entry")
      if [ -z "$from" ]; then
        if [ -e devenv.nix ] || [ -e devenv.yaml ]; then
          # Committed devenv.nix is checked out in the worktree; just grant trust
          devenv allow
        else
          # Untracked devenv.nix stays in the main checkout: bind to it
          devenv allow --from "path:$root"
        fi
        exit 0
      fi
      case "$from" in
        *:*) ;;                                            # flake ref or path:/abs
        /*)  from="path:$from" ;;                          # absolute path
        *)   from="path:$(cd "$root/$from" && pwd)" ;;     # relative to main checkout
      esac

      args=(--from "$from")
      while IFS= read -r profile; do
        args+=(--profile "$profile")
      done < <(jq -r '.profiles[]? // empty' <<<"$entry")

      devenv allow "''${args[@]}"
    '';
  };

  # amx-style launcher: pick a project (default: current repo, or any sesh),
  # write a prompt, and let workmux spin up a worktree + agent window.
  # The agent is workmux's configured default (global config: pi; projects
  # can override with `agent:` in .workmux.yaml).
  wmx = pkgs.writeShellApplication {
    name = "wmx";
    runtimeInputs = with pkgs; [
      gum
      sesh
      jq
      tmux
      git
      coreutils
    ];
    text = ''
      set -euo pipefail

      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        echo "Usage: wmx [prompt…]"
        echo
        echo "Pick a project, describe a task, and launch a workmux worktree"
        echo "with an agent working on it. With a prompt argument, skips the"
        echo "pickers and uses the current repo."
        exit 0
      fi

      # Non-interactive: `wmx "fix the flaky test"` uses the current repo
      prompt="''${*:-}"

      current_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
      current_name=$(basename "$current_root")

      path="$current_root"
      session=""

      # User aborts (Esc/ctrl-c in gum) are not errors: exit 0 quietly so
      # tmux doesn't report "wmx returned 1". Real failures (e.g. from
      # workmux add) still exit non-zero and get flagged.
      if [ -z "$prompt" ]; then
        choice=$(gum choose --header "Where should the agent work?" \
          "Current project: $current_name" \
          "Pick another project…") || exit 0
        if [ "$choice" = "Pick another project…" ]; then
          # Session name: authoritative for existing/configured sessions,
          # directory basename otherwise (matches how sesh names new ones)
          selection=$(sesh list --json -dH \
            | jq -r '.[] | (if .Src == "tmux" or .Src == "config" then .Name else (.Path | sub("/$";"") | split("/") | last) end) as $s | "\($s)\t\(.Path)\t\(.Icon // "")"' \
            | gum filter --placeholder "Pick a project…") || exit 0
          session=$(printf '%s' "$selection" | cut -f1)
          path=$(printf '%s' "$selection" | cut -f2)
        fi

        prompt=$(gum write --header "Task for the agent" \
          --placeholder "Describe the task… (ctrl-d when done)" \
          --char-limit 0 --height 8) || exit 0
      fi

      # Prompt-less launch: fall back to a hand-typed worktree title
      title=""
      if [ -z "$prompt" ]; then
        title=$(gum input --placeholder "Worktree title (empty to abort)") || exit 0
        [ -n "$title" ] || exit 0
      fi

      # Everything after this point — branch naming, provisioning, hooks,
      # agent launch — happens in the background. The user only hears
      # back via tmux notifications: an issue, or "created".
      prompt_file=$(mktemp)
      printf '%s' "$prompt" > "$prompt_file"

      if [ -n "''${TMUX:-}" ]; then
        nohup ${wmxCreate}/bin/wmx-create "$path" "$session" "$prompt_file" "$title" \
          </dev/null >/dev/null 2>&1 &
        tmux display-message "wmx: creating worktree in the background…"
      else
        ${wmxCreate}/bin/wmx-create "$path" "$session" "$prompt_file" "$title"
      fi
    '';
  };

  # Pane layout for `workmux open` in wmx-create: plain shells only.
  # `open` has no --no-pane-cmds, and workmux injects the configured
  # agent into any command-less pane — so every pane gets a harmless
  # no-op command. The agent itself is delivered by wmx-launch (via
  # devenvProfiles) once the shell reaches a prompt: workmux send-keys's pane
  # commands before fish is initialized and they get flushed.
  wmxOpenConfig = yaml'.generate "wmx-open-config" {
    panes = [
      {
        command = "true";
        focus = true;
      }
      {
        command = "true";
        split = "horizontal";
      }
    ];
  };

  # Detached worker spawned by wmx. Pipeline:
  #   1. name the branch with fm (Apple's on-device model; no API key,
  #      so no credential prompts from the background)
  #   2. provision with `workmux add --headless --json`: worktree, file
  #      ops, and post_create hooks (the devenv rebind), but no tmux.
  #      The JSON receipt replaces the old scraping of human output for
  #      the branch name and worktree path
  #   3. deliver the prompt file (workmux -P is also rejected headless)
  #   4. attach a workmux-managed tmux window with `workmux open`
  #   5. hand off to wmx-launch for the agent start
  # Name collisions are retried with a numeric suffix since there is no
  # user to ask.
  wmxCreate = pkgs.writeShellApplication {
    name = "wmx-create";
    runtimeInputs = with pkgs; [
      cfg.package
      tmux
      jq
      git
      coreutils
      gnugrep
      gnused
    ];
    # No errexit: failures must reach fail()/notify, not kill the
    # detached worker silently
    bashOptions = [
      "nounset"
      "pipefail"
    ];
    text = ''
      path=$1
      session=$2
      prompt_file=$3
      title=''${4:-}

      trap 'rm -f "$prompt_file"' EXIT

      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/wmx"
      mkdir -p "$state_dir"
      log="$state_dir/last-create.log"
      : > "$log"

      notify() {
        if [ -n "''${TMUX:-}" ]; then
          tmux display-message -d 8000 "wmx: $1"
        else
          echo "wmx: $1"
        fi
      }

      fail() {
        detail=$(grep -m1 -E '^(Error|Caused by:)' "$log" || true)
        notify "failed: $1 ''${detail:+— $detail}"
        exit 1
      }

      cd "$path" || fail "cd $path"

      # Branch naming: Apple's on-device model
      # (fm), --greedy for a deterministic answer, then slugify the first
      # usable line, capped at 50 chars and fewer than 6 hyphens (no
      # prose). No API key, so no credential prompts from the background.
      name_branch() {
        raw=$(fm respond --no-stream --greedy \
          --instructions 'Generate a concise git branch name based on the task description. Rules: 2-4 words, kebab-case, all lowercase, no prefix like feature/. Output ONLY the branch name.' \
          "$(cat "$prompt_file")" 2>>"$log") || return 1
        while IFS= read -r line; do
          name=$(printf '%s' "$line" \
            | tr '[:upper:]' '[:lower:]' \
            | sed -e 's/[^a-z0-9]\+/-/g' -e 's/^-\+//' -e 's/-\+$//' \
            | cut -c1-50 | sed -e 's/-\+$//')
          hyphens=$(printf '%s' "$name" | tr -cd '-' | wc -c | tr -d ' ')
          if [ -n "$name" ] && [ "$hyphens" -lt 6 ]; then
            printf '%s' "$name"
            return 0
          fi
        done <<< "$raw"
        return 1
      }

      auto_named=""
      if [ -s "$prompt_file" ]; then
        base=$(name_branch) || fail "branch naming (see $log)"
        auto_named=1
      elif [ -n "$title" ]; then
        base=$title
      else
        fail "no prompt or title"
      fi

      receipt=""
      branch=$base
      for suffix in "" 2 3 4 5; do
        [ -z "$suffix" ] || branch="$base-$suffix"
        : > "$log"
        if receipt=$(workmux add --headless --json "$branch" 2>>"$log"); then
          break
        fi
        receipt=""
        grep -q 'already exists' "$log" || fail "workmux add"
        [ -n "$auto_named" ] || fail "worktree for '$branch' already exists"
      done
      [ -n "$receipt" ] || fail "name kept colliding"

      suffix_note=""
      [ "$branch" = "$base" ] || suffix_note=" (renamed $branch)"

      wt_path=$(jq -r '.worktree_path' <<<"$receipt")
      handle=$(jq -r '.handle' <<<"$receipt")
      branch=$(jq -r '.branch' <<<"$receipt")
      printf '%s\n' "$receipt" >> "$log"

      # Prompt delivery, mirroring workmux's .workmux/PROMPT-<branch>.md
      # convention (path separators in the branch become dashes)
      safe_branch=$(printf '%s' "$branch" | sed 's/[/:\\]/-/g')
      has_prompt=""
      if [ -s "$prompt_file" ]; then
        mkdir -p "$wt_path/.workmux"
        cp "$prompt_file" "$wt_path/.workmux/PROMPT-$safe_branch.md"
        exclude=$(git -C "$wt_path" rev-parse --path-format=absolute --git-path info/exclude 2>/dev/null || true)
        if [ -n "$exclude" ]; then
          mkdir -p "$(dirname "$exclude")"
          grep -qx '.workmux/' "$exclude" 2>/dev/null || echo '.workmux/' >> "$exclude"
        fi
        has_prompt=1
      fi

      agent_name=${lib.escapeShellArg (cfg.settings.agent or "pi")}
      if [ -f .workmux.yaml ]; then
        a=$(sed -n 's/^agent:[[:space:]]*//p' .workmux.yaml | head -1)
        [ -n "$a" ] && agent_name="$a"
      fi

      if [ -n "''${TMUX:-}" ]; then
        if [ -z "$session" ]; then
          if [ -n "''${TMUX_PANE:-}" ]; then
            session=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}')
          else
            session=$(tmux display-message -p '#{session_name}')
          fi
          [ -n "$session" ] || fail "resolving current session"
          where="this session"
        else
          # Another project: the worktree window belongs in that project's
          # sesh session, creating it first if needed.
          # (has-session's -t parsing chokes on names containing . or :,
          # so match exactly against list-sessions instead)
          tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -Fxq "$session" \
            || tmux new-session -d -s "$session" -c "$path"
          where="session '$session'"
        fi

        # --parent-session always: besides placing the window, it keeps
        # `open` from stealing focus (open hard-codes focus_window, but
        # skips select-window when a parent session is set; windows are
        # created with new-window -d)
        workmux open "$handle" --parent-session "$session" \
          --config ${wmxOpenConfig} >>"$log" 2>&1 || fail "workmux open"

        nohup ${wmxLaunch}/bin/wmx-launch "$wt_path" "$agent_name" "$safe_branch" "$has_prompt" \
          </dev/null >/dev/null 2>&1 &

        notify "created '$branch' in $where$suffix_note — agent starting"
      elif tmux list-sessions >/dev/null 2>&1; then
        # Outside tmux but a server is running: attach to the most
        # recently attached session (open can't pick one itself)
        session=$(tmux list-sessions -F '#{session_last_attached} #{session_name}' \
          | sort -rn | head -1 | cut -d' ' -f2-)
        [ -n "$session" ] || fail "resolving current session"
        workmux open "$handle" --parent-session "$session" \
          --config ${wmxOpenConfig} >>"$log" 2>&1 || fail "workmux open"
        nohup ${wmxLaunch}/bin/wmx-launch "$wt_path" "$agent_name" "$safe_branch" "$has_prompt" \
          </dev/null >/dev/null 2>&1 &
        notify "created '$branch' in session '$session'$suffix_note — agent starting"
      else
        notify "provisioned '$branch'$suffix_note at $wt_path — run 'workmux open $handle' inside tmux"
      fi
    '';
  };

  # Spawned detached by wmx after the worktree exists: finds the new
  # window's focused pane, waits for its shell to reach a prompt (fish
  # init + devenv hook can take 10s+ in devenv projects), then sends the
  # agent command. Runs in the background so wmx — and its popup — can
  # exit immediately instead of blocking on worktree setup.
  wmxLaunch = pkgs.writeShellApplication {
    name = "wmx-launch";
    runtimeInputs = with pkgs; [
      tmux
      coreutils
      gnugrep
      gawk
    ];
    text = ''
      set -euo pipefail

      wt_path=$1
      agent_name=$2
      branch=$3
      has_prompt=''${4:-}

      # The agent pane is the focused one in the new window; find it by cwd
      pane=""
      for _ in $(seq 1 30); do
        pane=$(tmux list-panes -a -F '#{pane_id} #{pane_active} #{pane_current_path}' \
          | awk -v p="$wt_path" '$2 == 1 && $3 == p {print $1; exit}')
        [ -n "$pane" ] && break
        sleep 1
      done
      [ -n "$pane" ] || exit 1

      # Wait for the first prompt (starship ❯). On timeout, send anyway:
      # a late command is better than none.
      for _ in $(seq 1 90); do
        tmux capture-pane -p -t "$pane" 2>/dev/null | grep -q '❯' && break
        sleep 2
      done

      # "<agent>-devenv" means the agent runs in the project's devenv,
      # like workmux's profiles of that name (devenvProfiles)
      case "$agent_name" in
        *-devenv) agent_name=''${agent_name%-devenv}; run="devenv shell -- $agent_name" ;;
        *)        run=$agent_name ;;
      esac
      if [ -n "$has_prompt" ]; then
        case "$agent_name" in
          # Match workmux's per-agent prompt-passing conventions
          claude) launch="$run -- \"\$(cat .workmux/PROMPT-$branch.md)\"" ;;
          *)      launch="$run \"\$(cat .workmux/PROMPT-$branch.md)\"" ;;
        esac
      else
        launch=$run
      fi
      tmux send-keys -t "$pane" "$launch" Enter
    '';
  };

  # Agents that can run inside a project's devenv. Each gets a workmux
  # profile "<agent>-devenv" that a project opts into with
  # `agent: <agent>-devenv` in its .workmux.yaml. workmux starts the agent
  # before the pane's shell hook loads devenv, so the profile loads it
  # itself: plain `devenv shell` follows the folder's binding (in-tree or
  # `devenv allow --from`), which workmux-devenv-rebind copies into each
  # new worktree.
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

  # Drop the worktree's devenv binding when the worktree is removed.
  unbind = pkgs.writeShellApplication {
    name = "workmux-devenv-unbind";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      allowed="''${XDG_DATA_HOME:-$HOME/.local/share}/devenv/allowed"
      wt="''${WM_WORKTREE_PATH:?}"

      [ -f "$allowed" ] || exit 0

      tmp=$(mktemp)
      jq -c --arg wt "$wt" 'select(.path != $wt)' "$allowed" > "$tmp"
      mv "$tmp" "$allowed"
    '';
  };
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
          "a" = {
            command = "tmux display-popup -EE -w 72 -h 20 wmx";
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

    home.packages = [
      cfg.package
      rebind
      unbind
      wmx
    ];

    xdg.configFile."workmux/config.yaml" = lib.mkIf (cfg.settings != { }) {
      source = yaml'.generate "workmux-config" cfg.settings;
    };

    programs.fish.shellAliases = cfg.shellAliases;

    programs.tmux.extraConfig = lib.mkIf config.programs.tmux.enable tmuxConfig;
  };
}
