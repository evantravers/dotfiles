{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.pi;
  jsonFormat = pkgs.formats.json { };
  # Relative to XDG_CONFIG_HOME
  agentDir = "pi/agent";
  agentDirAbs = "${config.xdg.configHome}/${agentDir}";
in
{
  options.programs.pi = {
    enable = lib.mkEnableOption "pi coding agent configuration";

    skills = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      example = lib.literalExpression ''{ hunk-review = "''${pkgs.llm-agents.hunk}/share/hunk/skills/hunk-review"; }'';
      description = "Skill folders to link into pi's agent dir, keyed by skill name.";
    };

    extensions = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      example = lib.literalExpression ''{ "clue-menu.ts" = ./.config/pi/agent/extensions/clue-menu.ts; }'';
      description = "Extension files or folders to link into pi's agent dir, keyed by filename.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.pi-coding-agent = {
      enable = true;
      package = pkgs.llm-agents.pi;
      configDir = agentDirAbs;
      mutableSettings = true;
      context = ./.config/pi/agent/AGENTS.md;

      # Merged into the live settings.json on activation while keeping it
      # writable for pi (/settings, pi install, changelog versions, model
      # switching). Omit runtime/ephemeral keys like defaultProvider,
      # defaultModel, and *ChangelogVersion so pi owns them.
      settings = {
        theme = "system";
        defaultThinkingLevel = "high";
        collapseChangelog = true;
        quietStartup = "header";
        terminal.showTerminalProgress = true;
        # pi ships from the llm-agents flake input, so `pi update` refreshes
        # the lock entry; rebuild with darwin/home-manager switch afterwards.
        selfUpdateCommand = [
          "nix"
          "flake"
          "update"
          "llm-agents"
          "--flake"
          "${config.home.homeDirectory}/src/github.com/evantravers/dotfiles"
        ];
        defaultTools = [
          "+codemode"
          "+tool_search"
        ];
        hideThinkingBlock = true;
        tuiMode = "regular";
        packages = [
          # All three are loaded through extensions/clue-menu.ts's Proxy so
          # their shortcuts live under the clue menu; `extensions = [ ]` keeps
          # pi managing installs/updates/skills without double-loading them.
          {
            source = "npm:pi-lens";
            extensions = [ ];
          }
          {
            source = "npm:pi-web-access";
            extensions = [ ];
          }
          {
            source = "npm:pi-warden";
            extensions = [ ];
          }
        ];
      };
    };

    programs.pi.extensions."clue-menu.ts" = ./.config/pi/agent/extensions/clue-menu.ts;

    xdg.configFile = lib.mkMerge [
      { "${agentDir}/clue-menu.json".source = ./.config/pi/agent/clue-menu.json; }
      (lib.mapAttrs' (
        name: source: lib.nameValuePair "${agentDir}/skills/${name}" { inherit source; }
      ) cfg.skills)
      (lib.mapAttrs' (
        name: source: lib.nameValuePair "${agentDir}/extensions/${name}" { inherit source; }
      ) cfg.extensions)
    ];

    # Extension configs that extensions/pi also write interactively; merge on
    # activation using the same Home Manager helper as mutableSettings.
    home.activation = {
      piWebSearchConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          path = "${agentDirAbs}/web-search.json";
          staticSettings = jsonFormat.generate "pi-web-search.json" { workflow = "summary-review"; };
        }
      );

      piLensConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          path = "${config.home.homeDirectory}/.pi-lens/config.json";
          staticSettings = jsonFormat.generate "pi-lens-config.json" {
            languages.elixir.lsp.server = "expert";
          };
        }
      );

      piWardenConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          path = "${agentDirAbs}/pi-warden/config.json";
          staticSettings = jsonFormat.generate "pi-warden-config.json" {
            typesafeBackend = "warden-s1";
            localModel.autoDownload = true;
          };
        }
      );
    };
  };
}
