{ pkgs, ... }:

{
  programs.fish.enable = true;

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  environment.systemPackages = with pkgs; [
    wget
    git

    # Container helper
    podman-compose

    # Core CLI & SSH essentials
    eza
    zellij
    curl
    jaq
    rsync
    ripgrep
    fd
    lsof
    file
    ouch
    bat
    fastfetch

    # Secrets
    sops
    age
    ssh-to-age

    # Hardware, disk & ZFS diagnostics
    smartmontools
    nvme-cli
    pciutils
    usbutils
    lm_sensors
    htop
    iotop
    gdu

    # Networking
    dnsutils
    ethtool
    iperf3
    tcpdump
  ];
}
