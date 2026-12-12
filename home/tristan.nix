{ pkgs, ... }:

let
  blessBootStatus = pkgs.writeShellScript "bless-boot-status" ''
    bless_state="$(${pkgs.systemd}/lib/systemd/systemd-bless-boot status 2>/dev/null || true)"
    failed="$(${pkgs.systemd}/bin/systemctl --failed --plain --no-legend 'bless-boot-*' 'systemd-bless-boot.service' 2>/dev/null | ${pkgs.gawk}/bin/awk '{print $1}' | ${pkgs.coreutils}/bin/paste -sd ',' -)"

    if [ -n "$failed" ]; then
      printf 'UNBLESSED (failed: %s)\n' "$failed"
    elif [ "$bless_state" = "good" ] || [ "$bless_state" = "clean" ]; then
      if ${pkgs.systemd}/bin/journalctl -b -1 -u 'bless-boot-*' -u systemd-bless-boot.service -p err --no-pager -q 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q .; then
        printf 'Previous boot failed — run: journalctl -b -1 -u "bless-boot-*" -u systemd-bless-boot\n'
      fi
    elif [ -n "$bless_state" ]; then
      printf 'UNBLESSED (%s)\n' "$bless_state"
    elif ! ${pkgs.systemd}/bin/systemctl is-active --quiet boot-complete.target; then
      printf 'UNBLESSED (boot-complete.target inactive)\n'
    elif ${pkgs.systemd}/bin/journalctl -b -1 -u 'bless-boot-*' -u systemd-bless-boot.service -p err --no-pager -q 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q .; then
      printf 'Previous boot failed — run: journalctl -b -1 -u "bless-boot-*" -u systemd-bless-boot\n'
    fi
  '';

  rebootStatus = pkgs.writeShellScript "reboot-status" ''
    target="/nix/var/nix/profiles/system"
    if [ ! -e "$target" ]; then
      target="/run/current-system"
    fi

    if [ ! -e /run/booted-system ] || [ ! -e "$target" ]; then
      printf 'Unknown\n'
      exit 0
    fi

    changed=""
    for item in kernel initrd kernel-modules; do
      if [ "$(${pkgs.coreutils}/bin/readlink -f "/run/booted-system/$item")" != "$(${pkgs.coreutils}/bin/readlink -f "$target/$item")" ]; then
        changed="''${changed:+$changed, }$item"
      fi
    done

    if ! ${pkgs.diffutils}/bin/cmp -s /run/booted-system/kernel-params "$target/kernel-params"; then
      changed="''${changed:+$changed, }kernel-params"
    fi

    if [ -n "$changed" ]; then
      printf 'Required (%s changed)\n' "$changed"
    else
      printf 'No\n'
    fi
  '';
in
{
  home.username = "tristan";
  home.homeDirectory = "/home/tristan";

  # This value determines the Home Manager release that your configuration is
  # compatible with. Do not change this after initial setup.
  home.stateVersion = "26.11";

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;

  programs.fish = {
    enable = true;
    functions = {
      rebuild = "nh os switch $argv -- --quiet";
      rebuild-boot = "nh os boot $argv -- --quiet";
    };
    interactiveShellInit = ''
      set -g fish_greeting ""
      if status is-login
        fastfetch
      end
    '';
  };

  programs.fastfetch = {
    enable = true;
    settings = {
      logo.padding.top = 1;
      display.separator = ": ";
      modules = [
        "title"
        "separator"
        "os"
        "host"
        "kernel"
        "uptime"
        "packages"
        "shell"
        "cpu"
        "memory"
        "swap"
        "disk"
        "localip"
        {
          type = "command";
          key = "Boot Bless";
          text = "${blessBootStatus}";
        }
        {
          type = "command";
          key = "Reboot";
          text = "${rebootStatus}";
        }
        "break"
        "colors"
      ];
    };
  };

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
