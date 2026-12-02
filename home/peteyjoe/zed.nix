{ lib, pkgs, ... }:

{
  programs.codex.enable = true;

  programs.zed-editor = {
    enable = true;

    defaultEditor = true;

    mutableUserSettings = false;
    mutableUserKeymaps = false;

    extraPackages = with pkgs; [
      nixd
      nixfmt
      nil
      jdk21
      ruby_3_4
      rubyPackages_3_4.solargraph
      ruff
      basedpyright
      haskell-language-server
      nodejs
      rust-analyzer
      rustc
      cargo
      rustfmt
      clippy
      gcc
      sql-formatter
      texlab
    ];

    extensions = [
      "nix"
      "haskell"
      "java"
      "html"
      "toml"
      "ruby"
      "dockerfile"
      "git-firefly"
      "pug"
      "sql"
      "latex"
      "catppuccin"
      "catppuccin-icons"
    ];

    userSettings = {
      theme = {
        mode = "dark";
        dark = "Catppuccin Mocha";
        light = "Catppuccin Latte";
      };

      icon_theme = {
        mode = "dark";
        dark = "Catppuccin Mocha";
        light = "Catppuccin Latte";
      };

      ui_font_size = 16;
      buffer_font_size = 15;

      format_on_save = "on";
      preferred_line_length = 150;

      semantic_tokens = "combined";

      load_direnv = "direct";

      # Use NixOS-compatible servers instead of Zed's downloaded binaries.
      lsp.rust-analyzer.binary.path = lib.getExe pkgs.rust-analyzer;
      lsp.texlab.binary.path = lib.getExe pkgs.texlab;

      languages.SQL.formatter.external.command = "sql-formatter";

      telemetry = {
        diagnostics = false;
        metrics = false;
      };

      edit_predictions = {
        provider = "none";
      };

      agent_servers = {
        "Codex (Nix)" = {
          type = "custom";
          command = lib.getExe pkgs.codex-acp;
        };

        "Claude (Nix)" = {
          type = "custom";
          command = lib.getExe pkgs.claude-agent-acp;
        };
      };
    };
  };
}
