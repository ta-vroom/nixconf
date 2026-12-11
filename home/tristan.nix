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
    # User-specific packages go here.
  ];

  # Example: manage Neovim config via Home Manager
  # (Or manage raw Lua files via `xdg.configFile."nvim".source = ./nvim;`)
  # programs.neovim = {
  #   enable = true;
  #   defaultEditor = true;
  #   viAlias = true;
  #   vimAlias = true;
  #   plugins = with pkgs.vimPlugins; [
  #     # telescope-nvim
  #     # nvim-treesitter.withAllGrammars
  #   ];
  #   extraLuaConfig = ''
  #     vim.opt.number = true
  #     vim.opt.relativenumber = true
  #   '';
  # };
}
