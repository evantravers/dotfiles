{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./email.nix
    ./git.nix
    ./helix.nix
    ./hunk.nix
    ./irc.nix
    ./jujutsu.nix
    ./llama-cpp.nix
    ./nvim.nix
    ./pi.nix
    ./rex.nix
    ./starship.nix
    ./tmux.nix
    ./workmux.nix
  ];

  # Skip building the home-manager option docs (`man home-configuration.nix`)
  manual = {
    manpages.enable = false;
    html.enable = false;
    json.enable = false;
  };

  xdg.enable = true;
  xdg.configFile."ghostty".source = .config/ghostty;
  xdg.configFile."fish/themes/zenbones.theme".source = .config/fish/themes/zenbones.theme;
  xdg.configFile."moxide/settings.toml".text = ''
    title_headings = false
  '';

  home = {
    stateVersion = "26.11";

    packages = with pkgs; [
      llm-agents.antigravity-cli
      llm-agents.claude-code
      llm-agents.opencode2
      llm-agents.openspec
      llm-agents.agent-browser
      amber
      devenv
      gh
      lua-language-server
      markdown-oxide
      nil
      nixd
      nixfmt
      rainfrog
      ripgrep
    ];

    sessionVariables = {
      CLAUDE_CODE_CERT_STORE = "bundled";
    };
  };

  programs = {
    # Shell
    fish = {
      enable = true;
      interactiveShellInit = ''
        set fish_greeting # N/A
        devenv hook fish | source
      '';
      shellAliases = {
        opencode = "op run --no-masking -- opencode";
      };
    };

    starship.enable = true;

    ssh = {
      enable = true;
      enableDefaultConfig = false;
    };

    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    nh = {
      enable = true;
      clean.enable = true;
      # The working checkout, not a store copy, so `nh … switch` builds
      # your current edits.
      flake = "${config.home.homeDirectory}/src/github.com/evantravers/dotfiles";
    };

    yazi = {
      enable = true;
      enableFishIntegration = true;
    };

    zoxide = {
      enable = true;
      enableFishIntegration = true;
    };

    man.generateCaches = false;

    # Multiplexer
    tmux.enable = true;

    # Trying rex as a tmux replacement; wt launches agent worktrees in it
    rex.enable = true;

    workmux = {
      enable = true;
      package = pkgs.llm-agents.workmux;
      settings = {
        nerdfont = true;
        merge_strategy = "rebase";
        base_branch = "auto";
        agent = "pi";
        # Always name branches with pi: it needs no project-specific env
        # (unlike claude, which needs e.g. CLAUDE_CONFIG_DIR from the
        # target project's devenv — unavailable at naming time)
        auto_name = {
          command = "pi -p";
        };
        post_create = [ "workmux-devenv-rebind" ];
        pre_remove = [ "workmux-devenv-unbind" ];
      };
    };

    # Source control
    git.enable = true;
    hunk.enable = true;
    jujutsu.enable = true;

    # Editors
    neovim = {
      enable = true;
      dap.enable = true;
      prose.enable = true;
    };

    helix.enable = false;

    # AI
    llama-cpp = {
      # mkDefault: machines without the hardware turn it off.
      enable = lib.mkDefault true;
      models = [
        {
          name = "gemma";
          label = "Gemma 4 26B-A4B";
          file = "gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
        }
        {
          name = "qwen";
          label = "Qwen 3.6 35B-A3B";
          file = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
        }
      ];
    };

    pi.enable = true;

    # Comms
    # mkDefault: both need `op read`, so machines without 1Password turn them off.
    email.enable = lib.mkDefault true;
    tiny.enable = lib.mkDefault true;
  };
}
