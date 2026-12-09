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
    home.packages = [ pkgs.llm-agents.pi ];

    home.sessionVariables = {
      PI_CODING_AGENT_DIR = "${config.xdg.configHome}/${agentDir}/";
    };

    xdg.configFile = lib.mapAttrs' (
      name: source: lib.nameValuePair "${agentDir}/skills/${name}" { inherit source; }
    ) cfg.skills;
  };
}
