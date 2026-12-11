{ config, lib, pkgs, ... }:

let
  cfg = config.services.rootlessQuadlets;
  enabledServices = lib.filterAttrs (_: svc: svc.enable) cfg;
  enabledList = lib.attrValues enabledServices;
  enabledUids = map (svc: svc.uid) enabledList;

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

  normalizeSecrets =
    secrets:
    if builtins.isList secrets then
      lib.genAttrs secrets (_: { })
    else
      secrets;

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
              description = "Static UID/GID for the service user and /etc/containers/systemd/users/<uid> directory.";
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

            sopsSecrets = lib.mkOption {
              type = lib.types.either (lib.types.listOf lib.types.str) (
                lib.types.attrsOf (lib.types.attrsOf lib.types.anything)
              );
              default = [ ];
              description = "sops-nix secrets owned by this service user (mode 0400), as a list of secret names or an attrset of per-secret overrides.";
            };

            validate = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether to validate Quadlet units at build time using podman-user-generator --user --dryrun.";
            };
          };
        }
      )
    );
    default = { };
    description = "Rootless Podman Quadlet services, each provisioned with an isolated nologin system user.";
  };

  config = lib.mkIf (enabledServices != { }) {
    assertions = [
      {
        assertion = lib.length enabledUids == lib.length (lib.unique enabledUids);
        message = "services.rootlessQuadlets: each enabled service must have a unique uid.";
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
        ) (normalizeSecrets svc.sopsSecrets)
      ) enabledServices
    );

    # Rootless Podman auto-update and weekly cleanup timers for lingering users.
    systemd.user.timers."podman-auto-update" = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "900";
        Persistent = true;
      };
    };

    systemd.user.services."podman-prune" = {
      description = "Prune unused rootless Podman data";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe pkgs.podman} system prune --force";
      };
    };

    systemd.user.timers."podman-prune" = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "weekly";
        RandomizedDelaySec = "1800";
        Persistent = true;
      };
    };
  };
}
