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
        ../modules/bless-boot.nix
        extraModule
      ];
    };

  evalQuadletWith =
    extraModule:
    lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/bless-boot.nix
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

  blessBootFailures =
    sys:
    builtins.filter (
      a: !a.assertion && lib.hasPrefix "boot.blessBoot." a.message
    ) sys.config.assertions;

  defaultSys = evalWith { };

  configuredSys = evalWith {
    users.groups.demo.gid = 2000;
    users.users.demo = {
      uid = 2000;
      group = "demo";
      isSystemUser = true;
      linger = true;
    };

    systemd.user.services.demo-app = { };

    boot.blessBoot = {
      requiredUnits = [ "sshd.service" ];
      checks = {
        ok.script = "true";
        rebooting = {
          script = "false";
          rebootOnFailure = true;
          timeoutSec = 30;
        };
        disabled = {
          enable = false;
          script = "true";
        };
      };
      requiredUserUnits = {
        demo = {
          unit = "demo-app.service";
        };
        disabled = {
          enable = false;
          user = "demo";
          unit = "ignored.service";
        };
      };
    };
  };

  missingUnitSys = evalWith {
    users.groups.demo.gid = 2000;
    users.users.demo = {
      uid = 2000;
      group = "demo";
      isSystemUser = true;
      linger = true;
    };

    boot.blessBoot.requiredUserUnits.demo.unit = "missing.service";
  };

  ignoredUnitSys = evalWith {
    users.groups.demo.gid = 2000;
    users.users.demo = {
      uid = 2000;
      group = "demo";
      isSystemUser = true;
      linger = true;
    };

    boot.blessBoot.requiredUserUnits.demo = {
      unit = "missing.service";
      ignoreMissing = true;
    };
  };

  globalIgnoredSys = evalWith {
    boot.blessBoot = {
      ignoreMissing = true;
      requiredUserUnits.demo.unit = "missing.service";
    };
  };

  quadletOkSys = evalQuadletWith {
    services.rootlessQuadlets.example-svc = {
      uid = 2000;
      validate = false;
      containers.example = { };
    };

    boot.blessBoot.requiredUserUnits.example-svc.unit = "example.service";
  };

  quadletTypoSys = evalQuadletWith {
    services.rootlessQuadlets.example-svc = {
      uid = 2000;
      validate = false;
      containers.example = { };
    };

    boot.blessBoot.requiredUserUnits.example-svc.unit = "typo.service";
  };

  defaultTargets = defaultSys.config.systemd.targets;
  defaultServices = defaultSys.config.systemd.services;
  cfgTargets = configuredSys.config.systemd.targets;
  cfgServices = configuredSys.config.systemd.services;

  assertions = [
    {
      name = "default-no-boot-complete-requires";
      ok =
        !(defaultTargets ? boot-complete)
        || (defaultTargets.boot-complete.requires or [ ]) == [ ];
    }
    {
      name = "default-no-bless-boot-services";
      ok = !(lib.any (lib.hasPrefix "bless-boot-") (builtins.attrNames defaultServices));
    }
    {
      name = "required-units-dropin";
      ok =
        (cfgTargets ? boot-complete)
        && cfgTargets.boot-complete.overrideStrategy == "asDropin"
        && builtins.elem "sshd.service" cfgTargets.boot-complete.requires
        && builtins.elem "sshd.service" cfgTargets.boot-complete.after;
    }
    {
      name = "check-ok-unit";
      ok =
        (cfgServices ? bless-boot-check-ok)
        && builtins.elem "boot-complete.target" cfgServices.bless-boot-check-ok.before
        && builtins.elem "boot-complete.target" cfgServices.bless-boot-check-ok.requiredBy
        && cfgServices.bless-boot-check-ok.serviceConfig.Type == "oneshot"
        && cfgServices.bless-boot-check-ok.serviceConfig.RemainAfterExit == true
        && !(cfgServices.bless-boot-check-ok.unitConfig ? FailureAction);
    }
    {
      name = "check-rebooting-unit";
      ok =
        (cfgServices ? bless-boot-check-rebooting)
        && (cfgServices.bless-boot-check-rebooting.unitConfig.FailureAction or null) == "reboot"
        && cfgServices.bless-boot-check-rebooting.serviceConfig.TimeoutStartSec == 30;
    }
    {
      name = "check-disabled-omitted";
      ok = !(cfgServices ? bless-boot-check-disabled);
    }
    {
      name = "user-check-demo-unit";
      ok =
        (cfgServices ? bless-boot-user-check-demo)
        && builtins.elem "user@2000.service" cfgServices.bless-boot-user-check-demo.after
        && builtins.elem "boot-complete.target" cfgServices.bless-boot-user-check-demo.before
        && builtins.elem "boot-complete.target" cfgServices.bless-boot-user-check-demo.requiredBy;
    }
    {
      name = "user-check-disabled-omitted";
      ok = !(cfgServices ? bless-boot-user-check-disabled);
    }
    {
      name = "configured-assertions-pass";
      ok = blessBootFailures configuredSys == [ ];
    }
    {
      name = "missing-user-unit-fails-assertion";
      ok = blessBootFailures missingUnitSys != [ ];
    }
    {
      name = "missing-user-unit-ignored";
      ok = blessBootFailures ignoredUnitSys == [ ];
    }
    {
      name = "missing-user-unit-global-ignored";
      ok = blessBootFailures globalIgnoredSys == [ ];
    }
    {
      name = "quadlet-unit-recognized";
      ok = blessBootFailures quadletOkSys == [ ];
    }
    {
      name = "quadlet-unit-typo-fails-assertion";
      ok = blessBootFailures quadletTypoSys != [ ];
    }
  ];

  failedAssertions = map (a: a.name) (builtins.filter (a: !a.ok) assertions);
in
{
  bless-boot-eval =
    if failedAssertions != [ ] then
      throw "bless-boot evaluation assertions failed: ${lib.concatStringsSep ", " failedAssertions}"
    else
      pkgs.runCommand "bless-boot-eval" { } "touch $out";

  bless-boot-vm = pkgs.testers.runNixOSTest {
    name = "bless-boot";

    nodes = {
      passing =
        { pkgs, ... }:
        {
          imports = [ ../modules/bless-boot.nix ];

          users.groups.demo.gid = 2000;
          users.users.demo = {
            uid = 2000;
            group = "demo";
            isSystemUser = true;
            linger = true;
          };

          systemd.user.services.demo-app = {
            wantedBy = [ "default.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${pkgs.coreutils}/bin/true";
            };
          };

          systemd.services.demo-sys = {
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${pkgs.coreutils}/bin/true";
            };
          };

          boot.blessBoot = {
            requiredUnits = [ "demo-sys.service" ];
            checks.ok.script = "true";
            requiredUserUnits.demo = {
              unit = "demo-app.service";
            };
          };
        };

      failing = _: {
        imports = [ ../modules/bless-boot.nix ];

        users.groups.demo.gid = 2000;
        users.users.demo = {
          uid = 2000;
          group = "demo";
          isSystemUser = true;
          linger = true;
        };

        boot.blessBoot = {
          checks.broken.script = "exit 1";
          requiredUserUnits.demo = {
            unit = "does-not-exist.service";
            ignoreMissing = true;
          };
        };
      };
    };

    testScript = ''
      start_all()

      passing.wait_for_unit("multi-user.target")
      passing.succeed("systemctl start boot-complete.target")
      passing.succeed("systemctl is-active boot-complete.target")
      passing.succeed("systemctl is-active demo-sys.service")
      passing.succeed("systemctl is-active bless-boot-check-ok.service")
      passing.succeed("systemctl is-active bless-boot-user-check-demo.service")

      failing.wait_for_unit("multi-user.target")
      failing.fail("systemctl start boot-complete.target")
      failing.fail("systemctl is-active boot-complete.target")
      failing.succeed("systemctl is-failed bless-boot-check-broken.service")
      failing.fail("systemctl start bless-boot-user-check-demo.service")
      failing.succeed("systemctl is-failed bless-boot-user-check-demo.service")
    '';
  };
}
