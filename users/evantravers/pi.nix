{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.pi;
  # Relative to XDG_CONFIG_HOME
  agentDir = "pi/agent";
in
{
  options.programs.pi = {
    enable = lib.mkEnableOption "pi coding agent configuration";

    skills = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      example = lib.literalExpression ''{ hunk-review = "''${pkgs.llm-agents.hunk}/skills/hunk-review"; }'';
      description = "Skill folders to link into pi's agent dir, keyed by skill name.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.pi-coding-agent = {
      enable = true;
      package = pkgs.llm-agents.pi;
      configDir = "${config.xdg.configHome}/${agentDir}";
      mutableSettings = true;

      # Merged into the live settings.json on activation while keeping it
      # writable for pi (/settings, pi install, changelog versions, model
      # switching). Omit runtime/ephemeral keys like defaultProvider,
      # defaultModel, and *ChangelogVersion so pi owns them.
      settings = {
        theme = "system";
        defaultThinkingLevel = "high";
        defaultTools = [
          "+codemode"
          "+tool_search"
        ];
        hideThinkingBlock = true;
        tuiMode = "regular";
        packages = [
          "npm:pi-lens"
          {
            source = "npm:pi-web-access";
            extensions = [ ];
          }
          "npm:pi-warden"
        ];
      };
    };

    xdg.configFile = lib.mapAttrs' (
      name: source: lib.nameValuePair "${agentDir}/skills/${name}" { inherit source; }
    ) cfg.skills;
  };
}
