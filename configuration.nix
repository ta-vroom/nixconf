# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ./modules/packages.nix
    ./modules/users.nix
    ./modules/rootless-quadlet.nix
    ./modules/service-users.nix
    ./modules/bless-boot.nix
  ];

  # Enable flakes and the modern nix CLI.
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  environment.systemPackages = with pkgs; [
    clevis
    tpm2-tools
  ];
  # Automatically clean old generations and hardlink-optimise the Nix store.
  programs.nh = {
    enable = true;
    flake = "/home/tristan/nixos-config";
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep-since 30d --keep 5";
    };
  };
  nix.optimise.automatic = true;

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Enable Automatic Boot Assessment (boot counting and boot blessing).
  boot.loader.systemd-boot.bootCounting = {
    enable = true;
    tries = 3;
  };

  boot.blessBoot.checks.network = {
    description = "Verify LAN connectivity on 10.0.0.0/24";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    timeoutSec = 120;
    rebootOnFailure = false;
    path = [
      pkgs.iputils
      pkgs.fping
      pkgs.gnugrep
      pkgs.coreutils
      pkgs.systemd
    ];
    script = ''
      set -euo pipefail

      deadline=$((SECONDS + 90))
      while [ "$SECONDS" -lt "$deadline" ]; do
        if ping -c 1 -W 2 10.0.0.1 >/dev/null 2>&1; then
          echo "Gateway 10.0.0.1 is reachable."
          exit 0
        fi

        peer="$(fping -a -r 0 -t 200 -g 10.0.0.0/24 2>/dev/null | grep -Ev '^(10\.0\.0\.10|10\.0\.0\.11)$' | head -n 1 || true)"
        if [ -n "$peer" ]; then
          echo "Gateway 10.0.0.1 unreachable, but LAN peer $peer responded."
          exit 0
        fi

        sleep 3
      done

      echo "No hosts reachable on 10.0.0.0/24 within 90s." >&2
      boot_status="$(${pkgs.systemd}/lib/systemd/systemd-bless-boot status 2>/dev/null || true)"
      if [ "$boot_status" = "indeterminate" ]; then
        echo "Unblessed trial boot detected (status=indeterminate); triggering reboot." >&2
        systemctl --no-block reboot
      fi
      exit 1
    '';
  };

  # Use the default LTS kernel (compatible with ZFS).
  boot.kernelPackages = pkgs.linuxPackages;
  # Enable ZFS support and maintenance services.
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;

  # Enable TPM2 support in userspace.
  security.tpm2 = {
    enable = true;
    pkcs11.enable = true;
    tctiEnvironment.enable = true;
  };

  boot.initrd = {
    # Include TPM2 drivers and the Intel NIC driver (e1000e for lan0/lan1) in stage-1.
    availableKernelModules = [
      "tpm_tis"
      "tpm_crb"
      "e1000e"
    ];

    # 1. Enable stage-1 TPM2 and early-boot networking
    systemd.tpm2.enable = true;
    systemd.services.clevis-luks-askpass.path = [ pkgs.tpm2-tools ];
    systemd.network = {
      enable = true;
      networks = {
        "10-lan0" = {
          matchConfig.MACAddress = "3c:ec:ef:29:1f:68";
          address = [ "10.0.0.10/24" ];
          dns = [ "10.0.0.1" ];
          routes = [
            {
              Gateway = "10.0.0.1";
              Metric = 100;
            }
          ];
          networkConfig.DHCP = "no";
        };
        "10-lan1" = {
          matchConfig.MACAddress = "3c:ec:ef:29:1f:69";
          address = [ "10.0.0.11/24" ];
          dns = [ "10.0.0.1" ];
          routes = [
            {
              Gateway = "10.0.0.1";
              Metric = 200;
            }
          ];
          networkConfig.DHCP = "no";
        };
      };
      wait-online = {
        enable = true;
        anyInterface = true;
      };
    };

    # 2. Enable Clevis askpass agent in initrd for Tang + TPM2
    clevisLuksAskpass = {
      enable = true;
      useTang = true;
    };

    # 3. Merge with hardware-configuration.nix's "root" LUKS mapping
    luks.devices."root" = {
      device = "/dev/disk/by-uuid/93c49563-aa05-4d7b-bb96-509a45677b81";
      allowDiscards = true; # Optional: if using SSD/NVMe
    };
  };

  services.zfs.autoScrub.enable = true;
  services.zfs.trim.enable = true;
  # boot.zfs.extraPools = [ "tank" ]; # Uncomment to auto-import additional pools at boot

  # Swap file on XFS root (inside LUKS) with zswap compressed in-RAM cache.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 8 * 1024; # 8 GiB (in MiB)
    }
  ];
  boot.kernelParams = [
    "zswap.enabled=1"
    "zswap.compressor=zstd"
    "zswap.shrinker_enabled=1"
  ];

  # Use the Supermicro BMC watchdog (petted by systemd) instead of intel_oc_wdt.
  boot.kernelModules = [ "ipmi_watchdog" ];
  boot.blacklistedKernelModules = [ "intel_oc_wdt" ];

  systemd.settings.Manager = {
    RuntimeWatchdogSec = "60s";
    RebootWatchdogSec = "10min";
  };

  networking.hostName = "nautilus"; # Define your hostname.
  networking.hostId = "5b62f278"; # Required by ZFS (derived from /etc/machine-id)

  # Use systemd-networkd and systemd-resolved for networking.
  networking.useNetworkd = true;
  networking.useDHCP = false;
  services.resolved.enable = true;

  systemd.network.links = {
    "10-lan0" = {
      matchConfig.PermanentMACAddress = "3c:ec:ef:29:1f:68";
      linkConfig.Name = "lan0";
    };
    "10-lan1" = {
      matchConfig.PermanentMACAddress = "3c:ec:ef:29:1f:69";
      linkConfig.Name = "lan1";
    };
  };

  systemd.network.networks = {
    "10-lan0" = {
      matchConfig.MACAddress = "3c:ec:ef:29:1f:68";
      address = [ "10.0.0.10/24" ];
      dns = [ "10.0.0.1" ];
      routes = [
        {
          Gateway = "10.0.0.1";
          Metric = 100;
        }
      ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "routable";
    };

    "10-lan1" = {
      matchConfig.MACAddress = "3c:ec:ef:29:1f:69";
      address = [ "10.0.0.11/24" ];
      dns = [ "10.0.0.1" ];
      routes = [
        {
          Gateway = "10.0.0.1";
          Metric = 200;
        }
      ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "no";
    };
  };

  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
  };

  # Set your time zone.
  time.timeZone = "America/New_York";

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Select internationalisation properties.
  # i18n.defaultLocale = "en_US.UTF-8";
  # console = {
  #   font = "Lat2-Terminus16";
  #   keyMap = "us";
  #   useXkbConfig = true; # use xkb.options in tty.
  # };

  # Enable the X11 windowing system.
  # services.xserver.enable = true;

  # Configure keymap in X11
  # services.xserver.xkb.layout = "us";
  # services.xserver.xkb.options = "eurosign:e,caps:escape";

  # Enable CUPS to print documents.
  # services.printing.enable = true;

  # Enable sound.
  # services.pulseaudio.enable = true;
  # OR
  # services.pipewire = {
  #   enable = true;
  #   pulse.enable = true;
  # };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.libinput.enable = true;

  # programs.firefox.enable = true;
  security.polkit.enable = true;

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable Podman for container workloads.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    defaultNetwork.settings.dns_enabled = true;

    # Opt in normal users for per-user rootless Podman auto-update / auto-prune:
    # rootlessUsers.tristan = {
    #   autoUpdate.enable = true;
    #   autoPrune.enable = true;
    # };
  };

  # Enable SMART disk health monitoring.
  services.smartd.enable = true;

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;

  # Customize the TTY login banner (/etc/issue) and dynamic status (/run/issue.d).
  services.getty = {
    greetingLine = ''\e[2J\e[H\n (\m) - \l'';
    helpLine = lib.mkForce "";
  };

  systemd.services.tty-issue-status = {
    description = "Update TTY login banner status in /run/issue.d";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "boot-complete.target"
      "systemd-bless-boot.service"
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      ips="$(${pkgs.iproute2}/bin/ip -4 -o addr show scope global 2>/dev/null | ${pkgs.gawk}/bin/awk '{
        iface = $2
        sub(/\/.*/, "", $4)
        printf "%s%s (%s)", (n++ ? ", " : ""), $4, iface
      }')"
      if [ -z "$ips" ]; then
        ips="none"
      fi

      bless_state="$(${pkgs.systemd}/lib/systemd/systemd-bless-boot status 2>/dev/null || true)"
      failed="$(${pkgs.systemd}/bin/systemctl --failed --plain --no-legend 'bless-boot-*' 'systemd-bless-boot.service' 2>/dev/null | ${pkgs.gawk}/bin/awk '{print $1}' | ${pkgs.coreutils}/bin/paste -sd ',' -)"

      if [ -n "$failed" ]; then
        boot_status="UNBLESSED (failed: $failed)"
      elif [ "$bless_state" = "good" ] || [ "$bless_state" = "clean" ]; then
        if ${pkgs.systemd}/bin/journalctl -b -1 -u 'bless-boot-*' -u systemd-bless-boot.service -p err --no-pager -q 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q .; then
          boot_status="Blessed (previous boot failed)"
        else
          boot_status="Blessed"
        fi
      elif [ -n "$bless_state" ]; then
        boot_status="UNBLESSED ($bless_state)"
      elif ! ${pkgs.systemd}/bin/systemctl is-active --quiet boot-complete.target; then
        boot_status="UNBLESSED (boot-complete.target inactive)"
      elif ${pkgs.systemd}/bin/journalctl -b -1 -u 'bless-boot-*' -u systemd-bless-boot.service -p err --no-pager -q 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q .; then
        boot_status="Blessed (previous boot failed)"
      else
        boot_status="Blessed"
      fi

      ${pkgs.coreutils}/bin/mkdir -p /run/issue.d
      tmp="/run/issue.d/.10-status.issue.tmp"
      {
        printf 'IP:   %s\n' "$ips"
        printf 'Boot: %s\n\n' "$boot_status"
      } > "$tmp"
      ${pkgs.coreutils}/bin/mv -f "$tmp" /run/issue.d/10-status.issue

      ${pkgs.util-linux}/bin/agetty --reload || true
    '';
  };

  # Enable nix-ld so unpatched binaries (e.g. VS Code Remote-SSH server, Mason LSPs) work on NixOS.
  programs.nix-ld.enable = true;

  # Secrets management via sops-nix (decrypts using the host's SSH Ed25519 key).
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  # sops.defaultSopsFile = ./secrets/secrets.yaml;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}
