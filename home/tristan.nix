{ pkgs, ... }:

{
  home.username = "tristan";
  home.homeDirectory = "/home/tristan";

  # This value determines the Home Manager release that your configuration is
  # compatible with. Do not change this after initial setup.
  home.stateVersion = "26.11";

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;

  home.packages = with pkgs; [
    # Neovim plugin/Treesitter build dependencies & runtimes
    gcc
    gnumake
    unzip
    tree-sitter
    nodejs

    # Nix & Lua LSPs / formatters
    nixd
    nixfmt
    lua-language-server
    stylua
  ];

  # Manage ~/.config/nvim directly (e.g. LazyVim or kickstart.nvim), or
  # symlink an out-of-store directory from this repo (add `config` to args above):
  # xdg.configFile."nvim".source =
  #   config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/Projects/nixconf/home/nvim";
}
