{ config, lib, pkgs, ... }:

let
  cfg = config.services.rootlessQuadlets;
  enabledServices = lib.filterAttrs (_: svc: svc.enable) cfg;
  enabledList = lib.attrValues enabledServices;
  enabledUids = map (svc: svc.uid) enabledList;

  hexDigitToInt = {
    "0" = 0;
    "1" = 1;
    "2" = 2;
    "3" = 3;
    "4" = 4;
    "5" = 5;
    "6" = 6;
    "7" = 7;
    "8" = 8;
    "9" = 9;
    "a" = 10;
    "b" = 11;
    "c" = 12;
    "d" = 13;
    "e" = 14;
    "f" = 15;
  };

  hexToInt =
    hex:
    lib.foldl' (acc: ch: acc * 16 + hexDigitToInt.${ch}) 0 (lib.stringToCharacters hex);

  autoUidFor =
    name:
    50000 + (lib.mod (hexToInt (builtins.substring 0 8 (builtins.hashString "sha256" name))) 10000);

  unitValueType = lib.types.oneOf [
    lib.types.str
    lib.types.int
    lib.types.bool
  ];

  unitAttrType = lib.types.attrsOf (
    lib.types.attrsOf (
      lib.types.either unitValueType (lib.types.listOf unitValueType)
    )
  );

  unitEntryType = lib.types.either lib.types.str unitAttrType;

  quadletTypes = {
    containers = "container";
    networks = "network";
    volumes = "volume";
    pods = "pod";
    kube = "kube";
    images = "image";
    builds = "build";
  };

  mkUnitOption =
    ext:
    lib.mkOption {
      type = lib.types.attrsOf unitEntryType;
      default = { };
      description = "Quadlet .${ext} units keyed by base name (without .${ext}), as either raw INI strings or Nix attrsets.";
    };

  ensurePrimarySection =
    ext: unit:
    if builtins.isString unit || (unit ? ${ext}) then
      unit
    else
      { ${ext} = { }; } // unit;

  collectUnits =
    svc:
    let
      typedUnits = lib.concatMapAttrs (
        attr: ext:
        lib.mapAttrs' (
          unitName: unit:
          lib.nameValuePair "${unitName}.${ext}" (ensurePrimarySection ext unit)
        ) svc.${attr}
      ) quadletTypes;
    in
    typedUnits // svc.extraFiles;

  keyOverrides = {
    userNs = "UserNS";
    ip = "IP";
    ip6 = "IP6";
    ipv6 = "IPv6";
    dns = "DNS";
    dnsOption = "DNSOption";
    dnsSearch = "DNSSearch";
    uidMap = "UIDMap";
    gidMap = "GIDMap";
    subUidMap = "SubUIDMap";
    subGidMap = "SubGIDMap";
    hostname = "HostName";
  };

  toPascal =
    s:
    if s == "" then
      ""
    else if keyOverrides ? ${s} then
      keyOverrides.${s}
    else
      lib.toUpper (builtins.substring 0 1 s)
      + builtins.substring 1 (builtins.stringLength s - 1) s;

  renderValue = v: if builtins.isBool v then lib.boolToString v else toString v;

  renderEntry =
    key: val:
    let
      values = if builtins.isList val then val else [ val ];
    in
    map (v: "${toPascal key}=${renderValue v}") values;

  renderSection =
    section: entries:
    let
      lines = lib.concatLists (lib.mapAttrsToList renderEntry entries);
    in
    lib.concatStringsSep "\n" ([ "[${toPascal section}]" ] ++ lines);

  renderUnit =
    unit:
    if builtins.isString unit then
      unit
    else
      (lib.concatStringsSep "\n\n" (lib.mapAttrsToList renderSection unit)) + "\n";

  mkQuadletDir =
    name: svc:
    let
      rawDir = pkgs.linkFarm "quadlet-${name}-raw" (
        lib.mapAttrsToList (unitName: unit: {
          name = unitName;
          path = pkgs.writeText "${name}-${lib.replaceStrings [ "/" ] [ "-" ] unitName}" (renderUnit unit);
        }) (collectUnits svc)
      );
    in
    if !svc.validate then
      rawDir
    else
      pkgs.runCommand "quadlet-${name}" { } ''
        mkdir -p "$out"
        cp -L -r "${rawDir}/." "$out/"

        set +e
        HOME="$TMPDIR" \
        XDG_CONFIG_HOME="$TMPDIR" \
        QUADLET_UNIT_DIRS="$out" \
          "${pkgs.podman}/lib/systemd/user-generators/podman-user-generator" \
          --user --dryrun \
          >"$TMPDIR/stdout" 2>"$TMPDIR/stderr"
        rc=$?
        set -e

        if [ "$rc" -ne 0 ] \
          || grep -Eq 'converting .*:|Error:|error:|unsupported key' "$TMPDIR/stderr" \
          || [ ! -s "$TMPDIR/stdout" ]; then
          echo "Quadlet validation failed for service '${name}':" >&2
          cat "$TMPDIR/stderr" >&2
          exit 1
        fi
      '';

  serviceNames = lib.attrNames enabledServices;
  autoUpdateServices = lib.filterAttrs (_: svc: svc.autoUpdate.enable) enabledServices;
  autoPruneServices = lib.filterAttrs (_: svc: svc.autoPrune.enable) enabledServices;

  autoUpdateFlags =
    svc:
    [ "--rollback=${lib.boolToString svc.autoUpdate.rollback}" ]
    ++ svc.autoUpdate.flags;

  autoPruneFlags =
    svc:
    lib.optional svc.autoPrune.all "--all"
    ++ lib.optional svc.autoPrune.volumes "--volumes"
    ++ lib.optional (svc.autoPrune.until != null) "--filter=until=${svc.autoPrune.until}"
    ++ svc.autoPrune.flags;

  serviceUnitNames = lib.mapAttrs (
    _: svc: lib.attrNames (svc.containers // svc.pods // svc.kube)
  ) enabledServices;

  quadctlBin = pkgs.writeShellApplication {
    name = "quadctl";
    runtimeInputs = [
      pkgs.systemd
      pkgs.coreutils
    ];
    text = ''
      CONFIGURED_USERS=(${lib.escapeShellArgs serviceNames})
      PODMAN_BIN=${lib.escapeShellArg (lib.getExe pkgs.podman)}

      usage() {
        cat <<'EOF'
Usage:
  quadctl list
  quadctl status
  quadctl <user> <systemctl-action> [args...]
  quadctl <user> logs [unit] [journalctl-args...]
  quadctl <user> podman [podman-args...]
  quadctl <user> shell [container] [shell-args...]

Examples:
  quadctl list
  quadctl status
  quadctl example-svc status example
  quadctl example-svc restart example
  quadctl example-svc logs example -f
  quadctl example-svc podman ps
  quadctl example-svc shell
  quadctl example-svc shell example
EOF
      }

      require_user_or_root() {
        local target="$1"
        shift
        if [ "$(id -u)" -ne 0 ] && [ "$(id -un)" != "$target" ]; then
          exec sudo -- "$0" "$@"
        fi
      }

      require_root() {
        if [ "$(id -u)" -ne 0 ]; then
          exec sudo -- "$0" "$@"
        fi
      }

      run_podman_pipe() {
        local user="$1"
        shift
        systemd-run --user -M "''${user}@" --wait --quiet --collect --pipe "$PODMAN_BIN" "$@"
      }

      normalize_unit() {
        local unit="$1"
        case "$unit" in
          *.service|*.timer|*.socket|*.target|*.mount|*.path|*.slice|*.scope)
            printf '%s\n' "$unit"
            ;;
          *)
            printf '%s.service\n' "$unit"
            ;;
        esac
      }

      resolve_container() {
        local user="$1"
        local requested="''${2:-}"

        if [ -z "$requested" ]; then
          local running_raw
          running_raw="$(run_podman_pipe "$user" ps --format '{{.Names}}' | tr -d '\r' || true)"
          local -a running=()
          local line
          while IFS= read -r line; do
            if [ -n "$line" ]; then
              running+=("$line")
            fi
          done <<< "$running_raw"

          if [ "''${#running[@]}" -eq 0 ]; then
            echo "quadctl: no running containers found for user '$user'" >&2
            return 1
          elif [ "''${#running[@]}" -eq 1 ]; then
            printf '%s\n' "''${running[0]}"
            return 0
          else
            echo "quadctl: multiple running containers for user '$user'; specify one:" >&2
            printf '  %s\n' "''${running[@]}" >&2
            return 1
          fi
        fi

        if run_podman_pipe "$user" container exists "$requested"; then
          printf '%s\n' "$requested"
          return 0
        elif run_podman_pipe "$user" container exists "systemd-''${requested}"; then
          printf 'systemd-%s\n' "$requested"
          return 0
        else
          echo "quadctl: container '$requested' (or 'systemd-$requested') not found for user '$user'" >&2
          return 1
        fi
      }

      detect_shell() {
        local user="$1"
        local ctr="$2"
        local found

        # shellcheck disable=SC2016
        found="$(
          run_podman_pipe "$user" exec "$ctr" sh -c \
            'for s in bash zsh ash dash sh; do p=$(command -v "$s" 2>/dev/null) && [ -n "$p" ] && printf "%s\n" "$p" && exit 0; done; exit 1' \
            2>/dev/null | tr -d '\r' || true
        )"

        if [ -z "$found" ]; then
          found="$(
            run_podman_pipe "$user" exec "$ctr" bash -c 'command -v bash' \
              2>/dev/null | tr -d '\r' || true
          )"
        fi

        if [ -z "$found" ]; then
          echo "quadctl: no shell found in container '$ctr' (image may be scratch/distroless)" >&2
          return 1
        fi

        printf '%s\n' "$found"
      }

      cmd="''${1:-}"
      case "$cmd" in
        ""|-h|--help|help)
          usage
          exit 0
          ;;
        list)
          if [ "''${#CONFIGURED_USERS[@]}" -gt 0 ]; then
            printf '%s\n' "''${CONFIGURED_USERS[@]}"
          fi
          exit 0
          ;;
        status)
          require_root "$@"
          if [ "''${#CONFIGURED_USERS[@]}" -eq 0 ]; then
            echo "No enabled rootlessQuadlets users configured."
            exit 0
          fi
          for u in "''${CONFIGURED_USERS[@]}"; do
            echo "=== $u ==="
            systemctl --user -M "''${u}@" list-units --type=service --no-pager || true
          done
          exit 0
          ;;
      esac

      user="$1"
      shift

      action="''${1:-status}"
      if [ "$#" -gt 0 ]; then
        shift
      fi

      if ! uid="$(id -u "$user" 2>/dev/null)"; then
        echo "quadctl: unknown user '$user'" >&2
        exit 1
      fi

      require_user_or_root "$user" "$user" "$action" "$@"

      case "$action" in
        logs)
          if [ "$#" -gt 0 ] && [[ "$1" != -* ]]; then
            unit="$(normalize_unit "$1")"
            shift
            exec journalctl "_UID=$uid" "_SYSTEMD_USER_UNIT=$unit" "$@"
          else
            exec journalctl "_UID=$uid" "$@"
          fi
          ;;
        podman)
          run_mode="--pipe"
          if [ -t 0 ] && [ -t 1 ]; then
            run_mode="--pty"
          fi
          exec systemd-run --user -M "''${user}@" --wait --quiet --collect "$run_mode" "$PODMAN_BIN" "$@"
          ;;
        shell|sh)
          requested_ctr=""
          if [ "$#" -gt 0 ] && [[ "$1" != -* ]]; then
            requested_ctr="$1"
            shift
          fi

          ctr="$(resolve_container "$user" "$requested_ctr")"
          shell_path="$(detect_shell "$user" "$ctr")"

          echo "Entering $ctr ($shell_path)..." >&2

          run_mode="--pipe"
          exec_flags=(-i)
          if [ -t 0 ] && [ -t 1 ]; then
            run_mode="--pty"
            exec_flags=(-it)
          fi

          exec systemd-run --user -M "''${user}@" --wait --quiet --collect "$run_mode" \
            "$PODMAN_BIN" exec "''${exec_flags[@]}" "$ctr" "$shell_path" "$@"
          ;;
        *)
          exec systemctl --user -M "''${user}@" "$action" "$@"
          ;;
      esac
    '';
  };

  fishUsers = lib.concatStringsSep " " serviceNames;
  fishActions = "status start stop restart reload daemon-reload list-units list-timers cat logs podman shell sh";

  fishUnitCompletions = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: units:
      lib.concatMapStringsSep "\n" (
        u:
        "complete -c quadctl -f -n '__fish_seen_subcommand_from ${name}; and __fish_seen_subcommand_from status start stop restart reload cat logs shell sh' -a ${lib.escapeShellArg u}"
      ) units
    ) serviceUnitNames
  );

  fishCompletion = pkgs.writeText "quadctl.fish" ''
    complete -c quadctl -f -n 'not __fish_seen_subcommand_from list status help ${fishUsers}' -a 'list status help ${fishUsers}'
    complete -c quadctl -f -n '__fish_seen_subcommand_from ${fishUsers}; and not __fish_seen_subcommand_from ${fishActions}' -a '${fishActions}'
    ${fishUnitCompletions}
  '';

  bashUnitCases = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: units: ''
        ${lib.escapeShellArg name})
          units=${lib.escapeShellArg (lib.concatStringsSep " " units)}
          ;;''
    ) serviceUnitNames
  );

  bashCompletion = pkgs.writeText "quadctl.bash" ''
    _quadctl() {
      local cur
      cur="''${COMP_WORDS[COMP_CWORD]}"

      local users=${lib.escapeShellArg (lib.concatStringsSep " " serviceNames)}
      local top="list status help"
      local actions="status start stop restart reload daemon-reload list-units list-timers cat logs podman shell sh"

      if [[ "$COMP_CWORD" -eq 1 ]]; then
        COMPREPLY=( $(compgen -W "$top $users" -- "$cur") )
        return 0
      fi

      local user="''${COMP_WORDS[1]}"
      case "$user" in
        list|status|help|-h|--help)
          return 0
          ;;
      esac

      if [[ "$COMP_CWORD" -eq 2 ]]; then
        COMPREPLY=( $(compgen -W "$actions" -- "$cur") )
        return 0
      fi

      local action="''${COMP_WORDS[2]}"
      case "$action" in
        status|start|stop|restart|reload|cat|logs|shell|sh)
          if [[ "$COMP_CWORD" -eq 3 ]]; then
            local units=""
            case "$user" in
              ${bashUnitCases}
            esac
            COMPREPLY=( $(compgen -W "$units" -- "$cur") )
          fi
          ;;
      esac
    }
    complete -F _quadctl quadctl
  '';

  quadctl = pkgs.runCommand "quadctl" { } ''
    mkdir -p "$out/bin" \
      "$out/share/fish/vendor_completions.d" \
      "$out/share/bash-completion/completions"
    ln -s "${quadctlBin}/bin/quadctl" "$out/bin/quadctl"
    cp "${fishCompletion}" "$out/share/fish/vendor_completions.d/quadctl.fish"
    cp "${bashCompletion}" "$out/share/bash-completion/completions/quadctl"
  '';
in
{
  options.services.rootlessQuadlets = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether to enable this rootless Quadlet service user and its units.";
            };

            uid = lib.mkOption {
              type = lib.types.int;
              default = autoUidFor name;
              defaultText = lib.literalExpression "deterministic UID in 50000-59999 derived from service name";
              description = "Static UID/GID for the service user and /etc/containers/systemd/users/<uid> directory. Defaults to a deterministic UID in 50000-59999 derived from the service name.";
            };

            home = lib.mkOption {
              type = lib.types.str;
              default = "/var/lib/${name}";
              description = "Home directory for the service user and rootless container storage.";
            };

            extraGroups = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Extra supplementary groups for the service user.";
            };

            containers = mkUnitOption "container";
            networks = mkUnitOption "network";
            volumes = mkUnitOption "volume";
            pods = mkUnitOption "pod";
            kube = mkUnitOption "kube";
            images = mkUnitOption "image";
            builds = mkUnitOption "build";

            extraFiles = lib.mkOption {
              type = lib.types.attrsOf unitEntryType;
              default = { };
              description = "Additional Quadlet files or drop-ins (e.g. 'foo.container.d/override.conf') keyed by relative path.";
            };

            secrets = lib.mkOption {
              type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
              default = { };
              description = "sops-nix secrets owned by this service user (mode 0400), keyed by secret name.";
            };

            validate = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether to validate Quadlet units at build time using podman-user-generator --user --dryrun.";
            };

            autoUpdate = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to enable periodic podman auto-update for this service user.";
              };

              dates = lib.mkOption {
                type = lib.types.str;
                default = "daily";
                description = "Systemd OnCalendar schedule for podman auto-update.";
              };

              randomizedDelaySec = lib.mkOption {
                type = lib.types.either lib.types.int lib.types.str;
                default = "900";
                description = "RandomizedDelaySec for the podman auto-update timer.";
              };

              persistent = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether the podman auto-update timer catches up on missed runs.";
              };

              rollback = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to roll back to the previous image if an updated container fails to start (--rollback).";
              };

              flags = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "--dry-run" ];
                description = "Extra flags passed to podman auto-update.";
              };
            };

            autoPrune = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to enable periodic podman system prune for this service user.";
              };

              dates = lib.mkOption {
                type = lib.types.str;
                default = "weekly";
                description = "Systemd OnCalendar schedule for podman system prune.";
              };

              randomizedDelaySec = lib.mkOption {
                type = lib.types.either lib.types.int lib.types.str;
                default = "1800";
                description = "RandomizedDelaySec for the podman system prune timer.";
              };

              persistent = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether the podman system prune timer catches up on missed runs.";
              };

              all = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to remove all unused images, not just dangling ones (--all).";
              };

              until = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = "168h";
                example = "72h";
                description = "Only prune unused containers, networks, and images older than this Go duration (--filter=until=<value>). Set to null to disable.";
              };

              volumes = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Whether to also prune unused volumes (--volumes). Disabled by default to protect persistent data.";
              };

              flags = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "--filter=label=temp=true" ];
                description = "Extra flags passed to podman system prune --force.";
              };
            };
          };
        }
      )
    );
    default = { };
    description = "Rootless Podman Quadlet services, each provisioned with an isolated nologin system user.";
  };

  config = lib.mkMerge [
    {
      _module.args.secrets = lib.mapAttrs (_: s: s.path) config.sops.secrets;
    }
    (lib.mkIf (enabledServices != { }) {
    assertions = [
      {
        assertion = lib.length enabledUids == lib.length (lib.unique enabledUids);
        message = "services.rootlessQuadlets: each enabled service must have a unique uid (set an explicit uid if auto-assigned UIDs collide).";
      }
    ];

    users.groups = lib.mapAttrs (_: svc: {
      gid = svc.uid;
    }) enabledServices;

    users.users = lib.mapAttrs (name: svc: {
      uid = svc.uid;
      isSystemUser = true;
      group = name;
      home = svc.home;
      createHome = true;
      linger = true;
      autoSubUidGidRange = true;
      extraGroups = svc.extraGroups;
    }) enabledServices;

    environment.systemPackages = [ quadctl ];

    environment.etc = lib.mapAttrs' (
      name: svc:
      lib.nameValuePair "containers/systemd/users/${toString svc.uid}" {
        source = mkQuadletDir name svc;
      }
    ) (lib.filterAttrs (_: svc: collectUnits svc != { }) enabledServices);

    sops.secrets = lib.mkMerge (
      lib.mapAttrsToList (
        name: svc:
        lib.mapAttrs (
          _: secretCfg:
          {
            owner = name;
            group = name;
            mode = "0400";
          }
          // secretCfg
        ) svc.secrets
      ) enabledServices
    );

    # Per-service rootless Podman auto-update and cleanup services and timers.
    systemd.services =
      (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-update-${name}" {
          description = "Podman auto-update for rootless Quadlet user ${name}";
          requires = [ "user@${toString svc.uid}.service" ];
          after = [
            "user@${toString svc.uid}.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          serviceConfig.Type = "oneshot";
          script = ''
            exec ${pkgs.systemd}/bin/systemd-run \
              --user \
              --machine=${lib.escapeShellArg "${name}@.host"} \
              --wait \
              --collect \
              --pipe \
              --service-type=oneshot \
              --description=${lib.escapeShellArg "Podman auto-update for ${name}"} \
              ${lib.escapeShellArg (lib.getExe pkgs.podman)} \
              auto-update ${lib.escapeShellArgs (autoUpdateFlags svc)}
          '';
        }
      ) autoUpdateServices)
      // (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-prune-${name}" {
          description = "Podman system prune for rootless Quadlet user ${name}";
          requires = [ "user@${toString svc.uid}.service" ];
          after = [ "user@${toString svc.uid}.service" ];
          serviceConfig.Type = "oneshot";
          script = ''
            exec ${pkgs.systemd}/bin/systemd-run \
              --user \
              --machine=${lib.escapeShellArg "${name}@.host"} \
              --wait \
              --collect \
              --pipe \
              --service-type=oneshot \
              --description=${lib.escapeShellArg "Podman system prune for ${name}"} \
              ${lib.escapeShellArg (lib.getExe pkgs.podman)} \
              system prune --force ${lib.escapeShellArgs (autoPruneFlags svc)}
          '';
        }
      ) autoPruneServices);

    systemd.timers =
      (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-update-${name}" {
          description = "Timer for Podman auto-update (${name})";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = svc.autoUpdate.dates;
            RandomizedDelaySec = svc.autoUpdate.randomizedDelaySec;
            Persistent = svc.autoUpdate.persistent;
          };
        }
      ) autoUpdateServices)
      // (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-prune-${name}" {
          description = "Timer for Podman system prune (${name})";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = svc.autoPrune.dates;
            RandomizedDelaySec = svc.autoPrune.randomizedDelaySec;
            Persistent = svc.autoPrune.persistent;
          };
        }
      ) autoPruneServices);
  })
  ];
}
