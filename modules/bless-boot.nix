{
  config,
  lib,
  options,
  pkgs,
  ...
}:

let
  cfg = config.boot.blessBoot;
  enabledChecks = lib.filterAttrs (_: check: check.enable) cfg.checks;
  enabledUserUnits = lib.filterAttrs (_: u: u.enable) cfg.requiredUserUnits;
  checkedUserUnits = lib.filterAttrs (_: u: !u.ignoreMissing) enabledUserUnits;

  timeoutType = lib.types.either lib.types.int lib.types.str;

  userUnitMap = {
    services = "service";
    targets = "target";
    sockets = "socket";
    timers = "timer";
  };

  knownSystemdUserUnits = lib.concatLists (
    lib.mapAttrsToList (
      attr: ext:
      map (n: "${n}.${ext}") (
        builtins.attrNames (lib.filterAttrs (_: unitCfg: unitCfg.enable or true) config.systemd.user.${attr})
      )
    ) userUnitMap
  );

  quadletSuffixMap = {
    containers = ".service";
    kube = ".service";
    pods = "-pod.service";
    networks = "-network.service";
    volumes = "-volume.service";
    images = "-image.service";
    builds = "-build.service";
  };

  quadletUnitsFor =
    svc:
    lib.concatLists (
      lib.mapAttrsToList (
        attr: suffix:
        map (n: "${n}${suffix}") (builtins.attrNames (svc.${attr} or { }))
      ) quadletSuffixMap
    );

  knownUserUnitsFor =
    user:
    knownSystemdUserUnits
    ++ lib.optionals (
      (options.services ? rootlessQuadlets)
      && (config.services.rootlessQuadlets ? ${user})
      && config.services.rootlessQuadlets.${user}.enable
    ) (quadletUnitsFor config.services.rootlessQuadlets.${user});
in
{
  options.boot.blessBoot = {
    rebootOnFailure = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether generated boot-blessing check services trigger a system reboot on failure (FailureAction=reboot).";
    };

    ignoreMissing = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to skip NixOS build-time assertions that verify required user units and their users exist.";
    };

    requiredUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Existing system systemd units that boot-complete.target requires and waits for before systemd-bless-boot runs.";
    };

    checks = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to enable this boot-blessing check service.";
              };

              description = lib.mkOption {
                type = lib.types.str;
                default = "Boot-blessing check: ${name}";
                description = "Description for the generated systemd service.";
              };

              script = lib.mkOption {
                type = lib.types.lines;
                description = "Shell script executed by the check service; exiting non-zero blocks boot blessing.";
              };

              path = lib.mkOption {
                type = lib.types.listOf lib.types.package;
                default = [ ];
                description = "Additional packages added to PATH for the check script.";
              };

              after = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ "multi-user.target" ];
                description = "Systemd units that must start before this check runs.";
              };

              wants = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Systemd units wanted by this check service.";
              };

              timeoutSec = lib.mkOption {
                type = timeoutType;
                default = 60;
                description = "TimeoutStartSec for the check service.";
              };

              rebootOnFailure = lib.mkOption {
                type = lib.types.bool;
                default = cfg.rebootOnFailure;
                description = "Whether failure of this check triggers FailureAction=reboot.";
              };
            };
          }
        )
      );
      default = { };
      description = "Custom oneshot health-check services that must succeed before boot-complete.target is reached.";
    };

    requiredUserUnits = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Whether to enable this user-unit boot-blessing check.";
              };

              user = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = "Name of the lingering user running the target user systemd unit (defaults to the attribute name).";
              };

              unit = lib.mkOption {
                type = lib.types.str;
                description = "Name of the user systemd unit (e.g. 'example.service') that must become active.";
              };

              timeoutSec = lib.mkOption {
                type = timeoutType;
                default = 60;
                description = "TimeoutStartSec for waiting on the user unit to become active.";
              };

              rebootOnFailure = lib.mkOption {
                type = lib.types.bool;
                default = cfg.rebootOnFailure;
                description = "Whether failure or timeout triggers FailureAction=reboot.";
              };

              ignoreMissing = lib.mkOption {
                type = lib.types.bool;
                default = cfg.ignoreMissing;
                description = "Skip NixOS build-time existence assertions for this entry (e.g. for units managed by Home Manager or extraFiles).";
              };
            };
          }
        )
      );
      default = { };
      description = "Lingering user systemd units (such as rootless Quadlet services) that must become active before boot-complete.target.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (checkedUserUnits != { }) {
      assertions = lib.concatLists (
        lib.mapAttrsToList (
          name: u:
          let
            userExists = config.users.users ? ${u.user};
            userLinger = config.users.users.${u.user}.linger or false;
          in
          [
            {
              assertion = userExists;
              message = "boot.blessBoot.requiredUserUnits.${name}: user '${u.user}' does not exist in users.users (set ignoreMissing = true to bypass).";
            }
            {
              assertion = !userExists || userLinger;
              message = "boot.blessBoot.requiredUserUnits.${name}: user '${u.user}' must have linger = true (set ignoreMissing = true to bypass).";
            }
            {
              assertion = builtins.elem u.unit (knownUserUnitsFor u.user);
              message = "boot.blessBoot.requiredUserUnits.${name}: unit '${u.unit}' not found in systemd.user.* or services.rootlessQuadlets.${u.user} (set ignoreMissing = true to bypass).";
            }
          ]
        ) checkedUserUnits
      );
    })

    (lib.mkIf (cfg.requiredUnits != [ ]) {
      systemd.targets.boot-complete = {
        overrideStrategy = "asDropin";
        requires = cfg.requiredUnits;
        after = cfg.requiredUnits;
      };
    })

    (lib.mkIf (enabledChecks != { } || enabledUserUnits != { }) {
      systemd.services =
        (lib.mapAttrs' (
          name: check:
          lib.nameValuePair "bless-boot-check-${name}" {
            description = check.description;
            after = check.after;
            wants = check.wants;
            before = [ "boot-complete.target" ];
            requiredBy = [ "boot-complete.target" ];
            path = check.path;
            script = check.script;
            unitConfig = lib.optionalAttrs check.rebootOnFailure {
              FailureAction = "reboot";
            };
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              TimeoutStartSec = check.timeoutSec;
            };
          }
        ) enabledChecks)
        // (lib.mapAttrs' (
          name: u:
          let
            userExists = config.users.users ? ${u.user} && config.users.users.${u.user}.uid != null;
            userService = lib.optional userExists "user@${toString config.users.users.${u.user}.uid}.service";
            systemctl = "${pkgs.systemd}/bin/systemctl";
            machineArg = lib.escapeShellArg "${u.user}@.host";
            unitArg = lib.escapeShellArg u.unit;
          in
          lib.nameValuePair "bless-boot-user-check-${name}" {
            description = "Boot-blessing check for user unit ${u.unit} (${u.user})";
            after = [ "multi-user.target" ] ++ userService;
            before = [ "boot-complete.target" ];
            requiredBy = [ "boot-complete.target" ];
            unitConfig = lib.optionalAttrs u.rebootOnFailure {
              FailureAction = "reboot";
            };
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              TimeoutStartSec = u.timeoutSec;
            };
            script = ''
              while true; do
                if ${systemctl} --user --machine=${machineArg} is-active --quiet ${unitArg}; then
                  exit 0
                fi
                if ${systemctl} --user --machine=${machineArg} is-failed --quiet ${unitArg}; then
                  echo "User unit ${u.unit} for ${u.user} failed" >&2
                  exit 1
                fi
                load_state="$(${systemctl} --user --machine=${machineArg} show -p LoadState --value ${unitArg} 2>/dev/null || true)"
                case "$load_state" in
                  not-found|error|bad-setting|masked)
                    echo "User unit ${u.unit} for ${u.user} has LoadState=$load_state" >&2
                    exit 1
                    ;;
                esac
                ${pkgs.coreutils}/bin/sleep 1
              done
            '';
          }
        ) enabledUserUnits);
    })
  ];
}
