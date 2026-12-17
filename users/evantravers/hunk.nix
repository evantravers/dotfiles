{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.hunk;
  skill = "${pkgs.llm-agents.hunk}/share/hunk/skills/hunk-review";
in
{
  options.programs.hunk = {
    enable = lib.mkEnableOption "the hunk terminal diff viewer";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.llm-agents.hunk ];

    # link skills
    home.file.".claude/skills/hunk-review".source = skill;
    programs.pi.skills.hunk-review = skill;
  };
}
