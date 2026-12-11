{ config, lib, pkgs, ... }:

let
  cfg = config.services.rootlessQuadlets;
  enabledServices = lib.filterAttrs (_: svc: svc.enable) cfg;
  enabledList = lib.attrValues enabledServices;
  enabledUids = map (svc: svc.uid) enabledList;

  mkQuadletDir =
    name: svc:
    let
      rawDir = pkgs.linkFarm "quadlet-${name}-raw" (
        lib.mapAttrsToList (unitName: text: {
          name = unitName;
          path = pkgs.writeText "${name}-${unitName}" text;
        }) svc.units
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

            units = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              description = "Quadlet unit files keyed by filename (e.g. \"example.container\", \"app.network\").";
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
    ) (lib.filterAttrs (_: svc: svc.units != { }) enabledServices);
  };
}
