{
  nixpkgs,
  pkgs,
  system,
}:

let
  lib = nixpkgs.lib;

  evalWith =
    extraModule:
    lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/rootless-quadlet.nix
        {
          options.sops.secrets = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        }
        extraModule
      ];
    };

  defaultSys = evalWith { };

  configuredSys = evalWith {
    users.groups.alice.gid = 1000;
    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      group = "alice";
    };

    users.users.bob = {
      isNormalUser = true;
    };

    virtualisation.podman.rootlessUsers = {
      alice.enable = true;
      bob = {
        autoUpdate.dates = "hourly";
        autoPrune.volumes = true;
      };
    };

    services.rootlessQuadlets = {
      svc-default = {
        uid = 2000;
        validate = false;
        containers.app = { };
        containers.typed = {
          unit.description = "Typed container";
          container = {
            image = "docker.io/library/alpine:latest";
            autoUpdate = "registry";
            environment = {
              FOO = "bar";
              PORT = 8080;
            };
            label = {
              app = "demo";
            };
            extraConfig = {
              StopTimeout = 10;
            };
          };
          service.restart = "always";
          install.wantedBy = "default.target";
          rawConfig = "# custom raw line";
        };
        containers.raw = ''
          [Container]
          Image=docker.io/library/alpine:latest
        '';
      };

      svc-custom = {
        uid = 2001;
        validate = false;
        autoUpdate = {
          dates = "hourly";
          randomizedDelaySec = 60;
          persistent = false;
          rollback = false;
          flags = [ "--dry-run" ];
        };
        autoPrune = {
          dates = "monthly";
          randomizedDelaySec = "1h";
          persistent = false;
          all = false;
          until = null;
          volumes = true;
          flags = [ "--filter=label=temp=true" ];
        };
      };

      svc-no-maint = {
        uid = 2002;
        validate = false;
        autoUpdate.enable = false;
        autoPrune.enable = false;
      };

      svc-disabled = {
        uid = 2003;
        enable = false;
        validate = false;
      };

      svc-auto-a = {
        validate = false;
        containers.app = { };
      };

      svc-auto-b = {
        validate = false;
      };
    };
  };

  dupUidSys = evalWith {
    services.rootlessQuadlets = {
      first.uid = 2000;
      second.uid = 2000;
    };
  };

  autoUidCollisionSys = evalWith {
    services.rootlessQuadlets = {
      svc-auto-a.validate = false;
      explicit-collider = {
        uid = configuredSys.config.users.users.svc-auto-a.uid;
        validate = false;
      };
    };
  };

  invalidEnumSys = evalWith {
    services.rootlessQuadlets.bad = {
      validate = false;
      containers.app.container.autoUpdate = "bogus";
    };
  };

  unknownRootlessUserSys = evalWith {
    virtualisation.podman.rootlessUsers.nonexistent-user.enable = true;
  };

  overlapRootlessUserSys = evalWith {
    services.rootlessQuadlets.svc.uid = 2000;
    virtualisation.podman.rootlessUsers.svc.enable = true;
  };

  defaultServices = defaultSys.config.systemd.services;
  defaultTimers = defaultSys.config.systemd.timers;
  defaultUserServices = defaultSys.config.systemd.user.services;
  defaultUserTimers = defaultSys.config.systemd.user.timers;

  cfgUsers = configuredSys.config.users.users;
  cfgGroups = configuredSys.config.users.groups;
  cfgEtc = configuredSys.config.environment.etc;
  cfgServices = configuredSys.config.systemd.services;
  cfgTimers = configuredSys.config.systemd.timers;
  cfgUserServices = configuredSys.config.systemd.user.services;
  cfgUserTimers = configuredSys.config.systemd.user.timers;

  autoUidA = cfgUsers.svc-auto-a.uid;
  autoUidB = cfgUsers.svc-auto-b.uid;

  quadletMaintenanceUnit =
    name: lib.hasPrefix "quadlet-auto-update-" name || lib.hasPrefix "quadlet-auto-prune-" name;

  assertions = [
    {
      name = "default-no-quadlet-maintenance-services";
      ok = !(lib.any quadletMaintenanceUnit (builtins.attrNames defaultServices));
    }
    {
      name = "default-no-quadlet-maintenance-timers";
      ok = !(lib.any quadletMaintenanceUnit (builtins.attrNames defaultTimers));
    }
    {
      name = "default-no-global-user-timers";
      ok =
        !(defaultUserTimers ? podman-auto-update)
        && !(defaultUserTimers ? podman-prune)
        && !(defaultUserServices ? podman-prune);
    }
    {
      name = "configured-no-global-user-timers";
      ok =
        !(cfgUserTimers ? podman-auto-update)
        && !(cfgUserTimers ? podman-prune)
        && !(cfgUserServices ? podman-prune);
    }
    {
      name = "svc-default-auto-update-units";
      ok =
        (cfgServices ? quadlet-auto-update-svc-default)
        && (cfgTimers ? quadlet-auto-update-svc-default)
        && builtins.elem "user@2000.service" cfgServices.quadlet-auto-update-svc-default.requires
        && builtins.elem "user@2000.service" cfgServices.quadlet-auto-update-svc-default.after
        && builtins.elem "network-online.target" cfgServices.quadlet-auto-update-svc-default.after
        && builtins.elem "network-online.target" cfgServices.quadlet-auto-update-svc-default.wants
        && lib.hasInfix "svc-default@.host" cfgServices.quadlet-auto-update-svc-default.script
        && lib.hasInfix "auto-update" cfgServices.quadlet-auto-update-svc-default.script
        && lib.hasInfix "--rollback=true" cfgServices.quadlet-auto-update-svc-default.script
        && builtins.elem "timers.target" cfgTimers.quadlet-auto-update-svc-default.wantedBy
        && cfgTimers.quadlet-auto-update-svc-default.timerConfig.OnCalendar == "daily"
        && cfgTimers.quadlet-auto-update-svc-default.timerConfig.RandomizedDelaySec == "900"
        && cfgTimers.quadlet-auto-update-svc-default.timerConfig.Persistent == true;
    }
    {
      name = "svc-default-auto-prune-units";
      ok =
        (cfgServices ? quadlet-auto-prune-svc-default)
        && (cfgTimers ? quadlet-auto-prune-svc-default)
        && builtins.elem "user@2000.service" cfgServices.quadlet-auto-prune-svc-default.requires
        && builtins.elem "user@2000.service" cfgServices.quadlet-auto-prune-svc-default.after
        && lib.hasInfix "svc-default@.host" cfgServices.quadlet-auto-prune-svc-default.script
        && lib.hasInfix "system prune --force" cfgServices.quadlet-auto-prune-svc-default.script
        && lib.hasInfix "--all" cfgServices.quadlet-auto-prune-svc-default.script
        && lib.hasInfix "--filter=until=168h" cfgServices.quadlet-auto-prune-svc-default.script
        && !(lib.hasInfix "--volumes" cfgServices.quadlet-auto-prune-svc-default.script)
        && builtins.elem "timers.target" cfgTimers.quadlet-auto-prune-svc-default.wantedBy
        && cfgTimers.quadlet-auto-prune-svc-default.timerConfig.OnCalendar == "weekly"
        && cfgTimers.quadlet-auto-prune-svc-default.timerConfig.RandomizedDelaySec == "1800"
        && cfgTimers.quadlet-auto-prune-svc-default.timerConfig.Persistent == true;
    }
    {
      name = "svc-custom-settings";
      ok =
        (cfgServices ? quadlet-auto-update-svc-custom)
        && (cfgTimers ? quadlet-auto-update-svc-custom)
        && cfgTimers.quadlet-auto-update-svc-custom.timerConfig.OnCalendar == "hourly"
        && cfgTimers.quadlet-auto-update-svc-custom.timerConfig.RandomizedDelaySec == 60
        && cfgTimers.quadlet-auto-update-svc-custom.timerConfig.Persistent == false
        && lib.hasInfix "--rollback=false" cfgServices.quadlet-auto-update-svc-custom.script
        && lib.hasInfix "--dry-run" cfgServices.quadlet-auto-update-svc-custom.script
        && (cfgServices ? quadlet-auto-prune-svc-custom)
        && (cfgTimers ? quadlet-auto-prune-svc-custom)
        && cfgTimers.quadlet-auto-prune-svc-custom.timerConfig.OnCalendar == "monthly"
        && cfgTimers.quadlet-auto-prune-svc-custom.timerConfig.RandomizedDelaySec == "1h"
        && cfgTimers.quadlet-auto-prune-svc-custom.timerConfig.Persistent == false
        && !(lib.hasInfix "--all" cfgServices.quadlet-auto-prune-svc-custom.script)
        && !(lib.hasInfix "--filter=until=" cfgServices.quadlet-auto-prune-svc-custom.script)
        && lib.hasInfix "--volumes" cfgServices.quadlet-auto-prune-svc-custom.script
        && lib.hasInfix "--filter=label=temp=true" cfgServices.quadlet-auto-prune-svc-custom.script;
    }
    {
      name = "svc-no-maint-omits-units";
      ok =
        (cfgUsers ? svc-no-maint)
        && !(cfgServices ? quadlet-auto-update-svc-no-maint)
        && !(cfgTimers ? quadlet-auto-update-svc-no-maint)
        && !(cfgServices ? quadlet-auto-prune-svc-no-maint)
        && !(cfgTimers ? quadlet-auto-prune-svc-no-maint);
    }
    {
      name = "svc-disabled-omits-user-and-units";
      ok =
        !(cfgUsers ? svc-disabled)
        && !(cfgServices ? quadlet-auto-update-svc-disabled)
        && !(cfgTimers ? quadlet-auto-update-svc-disabled)
        && !(cfgServices ? quadlet-auto-prune-svc-disabled)
        && !(cfgTimers ? quadlet-auto-prune-svc-disabled);
    }
    {
      name = "duplicate-uid-fails-assertion";
      ok = builtins.any (
        a: !a.assertion && lib.hasPrefix "services.rootlessQuadlets:" a.message
      ) dupUidSys.config.assertions;
    }
    {
      name = "auto-uid-assigned-and-wired";
      ok =
        autoUidA >= 50000
        && autoUidA < 60000
        && autoUidB >= 50000
        && autoUidB < 60000
        && autoUidA != autoUidB
        && cfgGroups.svc-auto-a.gid == autoUidA
        && (cfgEtc ? "containers/systemd/users/${toString autoUidA}")
        && builtins.elem "user@${toString autoUidA}.service" cfgServices.quadlet-auto-update-svc-auto-a.requires
        && builtins.elem "user@${toString autoUidA}.service" cfgServices.quadlet-auto-prune-svc-auto-a.requires;
    }
    {
      name = "auto-uid-collision-fails-assertion";
      ok = builtins.any (
        a: !a.assertion && lib.hasPrefix "services.rootlessQuadlets:" a.message
      ) autoUidCollisionSys.config.assertions;
    }
    {
      name = "typed-and-raw-container-eval";
      ok =
        configuredSys.config.services.rootlessQuadlets.svc-default.containers.typed.container.autoUpdate
        == "registry"
        && builtins.isString configuredSys.config.services.rootlessQuadlets.svc-default.containers.raw;
    }
    {
      name = "invalid-quadlet-enum-rejected";
      ok =
        !(builtins.tryEval invalidEnumSys.config.services.rootlessQuadlets.bad.containers.app.container.autoUpdate)
        .success;
    }
    {
      name = "rootless-users-configured";
      ok =
        cfgUsers.alice.linger == true
        && cfgUsers.bob.linger == true
        && (cfgServices ? podman-user-auto-update-alice)
        && (cfgTimers ? podman-user-auto-update-alice)
        && (cfgServices ? podman-user-auto-prune-alice)
        && (cfgTimers ? podman-user-auto-prune-alice)
        && builtins.elem "user@1000.service" cfgServices.podman-user-auto-update-alice.requires
        && builtins.elem "user@1000.service" cfgServices.podman-user-auto-update-alice.after
        && (cfgServices ? podman-user-auto-update-bob)
        && cfgServices.podman-user-auto-update-bob.requires == [ ]
        && builtins.elem "systemd-logind.service" cfgServices.podman-user-auto-update-bob.after
        && cfgTimers.podman-user-auto-update-bob.timerConfig.OnCalendar == "hourly"
        && lib.hasInfix "--volumes" cfgServices.podman-user-auto-prune-bob.script;
    }
    {
      name = "unknown-rootless-user-fails-assertion";
      ok = builtins.any (
        a: !a.assertion && lib.hasPrefix "virtualisation.podman.rootlessUsers." a.message
      ) unknownRootlessUserSys.config.assertions;
    }
    {
      name = "overlap-rootless-user-fails-assertion";
      ok = builtins.any (
        a: !a.assertion && lib.hasPrefix "virtualisation.podman.rootlessUsers." a.message
      ) overlapRootlessUserSys.config.assertions;
    }
  ];

  failedAssertions = map (a: a.name) (builtins.filter (a: !a.ok) assertions);
in
{
  rootless-quadlet-eval =
    if failedAssertions != [ ] then
      throw "rootless-quadlet evaluation assertions failed: ${lib.concatStringsSep ", " failedAssertions}"
    else
      pkgs.runCommand "rootless-quadlet-eval" { } "touch $out";

  rootless-quadlet-vm = pkgs.testers.runNixOSTest {
    name = "rootless-quadlet";

    nodes.machine =
      { lib, ... }:
      {
        imports = [ ../modules/rootless-quadlet.nix ];

        options.sops.secrets = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };

        config = {
          virtualisation.podman.enable = true;

          users.groups.alice.gid = 1000;
          users.users.alice = {
            isNormalUser = true;
            uid = 1000;
            group = "alice";
            linger = true;
          };

          users.groups.bob.gid = 1001;
          users.users.bob = {
            isNormalUser = true;
            uid = 1001;
            group = "bob";
          };

          virtualisation.podman.rootlessUsers.bob.enable = true;

          services.rootlessQuadlets = {
            svc-a = {
              uid = 2000;
              volumes.data = { };
              containers.typed = {
                unit.description = "Typed container";
                container = {
                  image = "docker.io/library/alpine:latest";
                  autoUpdate = "registry";
                  environment = {
                    FOO = "bar";
                    PORT = 8080;
                  };
                  label = {
                    app = "demo";
                  };
                  extraConfig = {
                    StopTimeout = 10;
                  };
                };
                service.restart = "always";
                install.wantedBy = "default.target";
                rawConfig = "# custom raw line";
              };
              containers.raw = ''
                [Container]
                Image=docker.io/library/alpine:latest
              '';
            };

            svc-b = {
              uid = 2001;
              autoUpdate.enable = false;
              autoPrune.enable = false;
            };
          };
        };
      };

    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("user@2000.service")
      machine.wait_for_unit("user@2001.service")
      machine.wait_for_unit("user@1000.service")
      machine.wait_for_unit("user@1001.service")

      machine.succeed("grep -q '^Environment=FOO=bar$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^Environment=PORT=8080$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^Label=app=demo$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^AutoUpdate=registry$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^StopTimeout=10$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^Restart=always$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^WantedBy=default.target$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("grep -q '^# custom raw line$' /etc/containers/systemd/users/2000/typed.container")
      machine.succeed("test -f /etc/containers/systemd/users/2000/raw.container")

      machine.succeed("systemctl is-active quadlet-auto-update-svc-a.timer")
      machine.succeed("systemctl is-active quadlet-auto-prune-svc-a.timer")

      machine.fail("systemctl cat quadlet-auto-update-svc-b.timer")
      machine.fail("systemctl cat quadlet-auto-prune-svc-b.timer")

      machine.fail("systemctl --user --machine=alice@.host is-active podman-auto-update.timer")
      machine.fail("systemctl --user --machine=alice@.host is-active podman-prune.timer")
      machine.fail("systemctl cat podman-user-auto-update-alice.timer")

      machine.succeed("systemctl is-active podman-user-auto-update-bob.timer")
      machine.succeed("systemctl is-active podman-user-auto-prune-bob.timer")
      machine.succeed("systemctl start podman-user-auto-update-bob.service")
      machine.succeed("systemctl start podman-user-auto-prune-bob.service")

      machine.succeed("systemctl start quadlet-auto-update-svc-a.service")
      machine.succeed("systemctl start quadlet-auto-prune-svc-a.service")
    '';
  };
}
