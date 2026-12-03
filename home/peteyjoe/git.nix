{ ... }:

{
  programs.gh = {
    enable = true;
    settings.git_protocol = "ssh";
    gitCredentialHelper.enable = false;
  };

  programs.git = {
    enable = true;

    settings = {
      user = {
        name = "Peter";
        email = "git@peteyjoe.com";
      };

      init.defaultBranch = "master";

      pull.rebase = false;
    };
  };
}

