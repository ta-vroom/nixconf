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
    lib.types.path
    lib.types.int
    lib.types.bool
  ];

  strOrPath = lib.types.either lib.types.str lib.types.path;

  oneOrList = t: lib.types.coercedTo t (x: [ x ]) (lib.types.listOf t);

  extraConfigType = lib.types.attrsOf (
    lib.types.either unitValueType (lib.types.listOf unitValueType)
  );

  kvType = lib.types.either (lib.types.listOf lib.types.str) (lib.types.attrsOf unitValueType);

  unitAttrType = lib.types.attrsOf extraConfigType;

  unitEntryType = lib.types.either lib.types.str unitAttrType;

  keyOverrides = {
    userNs = "UserNS";
    ip = "IP";
    ip6 = "IP6";
    ipv6 = "IPv6";
    ipRange = "IPRange";
    dns = "DNS";
    dnsOption = "DNSOption";
    dnsSearch = "DNSSearch";
    disableDNS = "DisableDNS";
    ipamDriver = "IPAMDriver";
    uidMap = "UIDMap";
    gidMap = "GIDMap";
    subUidMap = "SubUIDMap";
    subGidMap = "SubGIDMap";
    hostname = "HostName";
    os = "OS";
    tlsVerify = "TLSVerify";
    forceRM = "ForceRM";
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

  mkOpt =
    type: default: description:
    lib.mkOption {
      inherit type default description;
    };

  mkNullStr = description: mkOpt (lib.types.nullOr strOrPath) null description;
  mkNullBool = description: mkOpt (lib.types.nullOr lib.types.bool) null description;
  mkNullInt = description: mkOpt (lib.types.nullOr lib.types.int) null description;
  mkNullScalar =
    description:
    mkOpt (lib.types.nullOr (lib.types.either lib.types.int lib.types.str)) null description;
  mkList = description: mkOpt (oneOrList lib.types.str) [ ] description;
  mkPathList = description: mkOpt (oneOrList strOrPath) [ ] description;
  mkKv = description: mkOpt kvType { } description;
  mkExtraConfig =
    section:
    mkOpt extraConfigType { } "Additional raw key=value entries for the [${toPascal section}] section.";

  unitSectionOptions = {
    description = mkNullStr "Human-readable description of the unit.";
    documentation = mkList "Documentation URIs for the unit.";
    after = mkList "Units that must start before this unit.";
    before = mkList "Units that must start after this unit.";
    wants = mkList "Weakly required units.";
    requires = mkList "Strongly required units.";
    bindsTo = mkList "Units this unit is bound to.";
    partOf = mkList "Units whose stop/restart propagates to this unit.";
    conflicts = mkList "Units that conflict with this unit.";
    conditionPathExists = mkNullStr "Check that a path exists before starting.";
    extraConfig = mkExtraConfig "unit";
  };

  serviceSectionOptions = {
    restart = mkOpt (lib.types.nullOr (
      lib.types.enum [
        "no"
        "on-success"
        "on-failure"
        "on-abnormal"
        "on-watchdog"
        "on-abort"
        "always"
      ]
    )) null "When the systemd service should restart.";
    restartSec = mkNullScalar "Time to sleep before restarting the service.";
    timeoutStartSec = mkNullScalar "Maximum time to wait for service startup.";
    timeoutStopSec = mkNullScalar "Maximum time to wait for service stop.";
    execStartPre = mkList "Commands executed before starting the service.";
    execStartPost = mkList "Commands executed after starting the service.";
    execStopPost = mkList "Commands executed after stopping the service.";
    extraConfig = mkExtraConfig "service";
  };

  installSectionOptions = {
    wantedBy = mkList "Units/targets that want this unit (e.g. default.target).";
    requiredBy = mkList "Units/targets that require this unit.";
    alias = mkList "Additional names for this unit.";
    extraConfig = mkExtraConfig "install";
  };

  quadletSectionOptions = {
    defaultDependencies = mkNullBool "Whether Quadlet adds default network-online dependencies.";
    extraConfig = mkExtraConfig "quadlet";
  };

  containerSectionOptions = {
    image = mkNullStr "Container image reference (or .image/.build unit).";
    containerName = mkNullStr "Explicit container name.";
    autoUpdate = mkOpt (lib.types.nullOr (
      lib.types.enum [
        "registry"
        "local"
      ]
    )) null "Podman auto-update policy.";
    exec = mkNullStr "Command/arguments to run in the container.";
    entrypoint = mkNullStr "Override the container image entrypoint.";
    workingDir = mkNullStr "Working directory inside the container.";
    publishPort = mkList "Port mappings (e.g. 127.0.0.1:8080:80).";
    exposeHostPort = mkList "Ports exposed from the host.";
    network = mkList "Networks or .network units to connect.";
    networkAlias = mkList "Network aliases for the container.";
    ip = mkNullStr "Static IPv4 address.";
    ip6 = mkNullStr "Static IPv6 address.";
    hostname = mkNullStr "Container hostname.";
    dns = mkList "Custom DNS servers.";
    dnsOption = mkList "Custom DNS options.";
    dnsSearch = mkList "Custom DNS search domains.";
    volume = mkList "Volumes, bind mounts, or .volume units.";
    mount = mkList "Mount specifications passed to --mount.";
    tmpfs = mkList "Tmpfs mounts inside the container.";
    environment = mkKv "Environment variables (attrset of NAME = val or list of NAME=val).";
    environmentFile = mkPathList "Paths to environment files.";
    environmentHost = mkNullBool "Pass all host environment variables into the container.";
    label = mkKv "Container labels (attrset or list of KEY=VAL).";
    annotation = mkKv "Container annotations (attrset or list of KEY=VAL).";
    secret = mkList "Podman secrets to mount or expose as env vars.";
    pod = mkNullStr "Pod or .pod unit to join.";
    user = mkNullScalar "User (UID or name[:group]) inside the container.";
    group = mkNullScalar "Group (GID or name) inside the container.";
    userNs = mkNullStr "User namespace mode (e.g. auto, keep-id, host).";
    uidMap = mkList "UID mappings for the user namespace.";
    gidMap = mkList "GID mappings for the user namespace.";
    subUidMap = mkNullStr "SubUID mapping name from /etc/subuid.";
    subGidMap = mkNullStr "SubGID mapping name from /etc/subgid.";
    addCapability = mkList "Linux capabilities to add.";
    dropCapability = mkList "Linux capabilities to drop.";
    noNewPrivileges = mkNullBool "Prevent gaining additional privileges.";
    readOnly = mkNullBool "Mount container root filesystem read-only.";
    readOnlyTmpfs = mkNullBool "Mount read-write tmpfs on /run, /tmp, /var/tmp when readOnly=true.";
    addDevice = mkList "Host devices to pass into the container.";
    securityLabelDisable = mkNullBool "Disable SELinux/security labeling.";
    securityLabelType = mkNullStr "Security label type.";
    securityLabelLevel = mkNullStr "Security label level.";
    seccompProfile = mkNullStr "Path to a custom seccomp profile.";
    shmSize = mkNullStr "Size of /dev/shm.";
    timezone = mkNullStr "Timezone inside the container.";
    ulimit = mkList "Ulimit settings.";
    pidsLimit = mkNullInt "Maximum number of PIDs in the container.";
    pull = mkOpt (lib.types.nullOr (
      lib.types.enum [
        "always"
        "missing"
        "never"
        "newer"
      ]
    )) null "Image pull policy.";
    runInit = mkNullBool "Run an init process inside the container.";
    stopSignal = mkNullStr "Signal used to stop the container.";
    stopTimeout = mkNullInt "Seconds to wait before killing the container.";
    logDriver = mkNullStr "Logging driver for the container.";
    logOpt = mkList "Logging driver options.";
    healthCmd = mkNullStr "Healthcheck command.";
    healthInterval = mkNullStr "Healthcheck interval.";
    healthRetries = mkNullInt "Healthcheck retries before unhealthy.";
    healthStartPeriod = mkNullStr "Healthcheck startup grace period.";
    healthTimeout = mkNullStr "Healthcheck command timeout.";
    healthOnFailure = mkOpt (lib.types.nullOr (
      lib.types.enum [
        "none"
        "kill"
        "restart"
        "stop"
      ]
    )) null "Action when container becomes unhealthy.";
    notify = mkOpt (lib.types.nullOr (
      lib.types.either lib.types.bool (lib.types.enum [ "healthy" ])
    )) null "Enable sd_notify support (true or healthy).";
    podmanArgs = mkList "Extra arguments passed to podman run.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "container";
  };

  networkSectionOptions = {
    networkName = mkNullStr "Explicit network name.";
    driver = mkNullStr "Network driver (e.g. bridge, macvlan, ipvlan).";
    subnet = mkList "Network subnet CIDR(s).";
    gateway = mkList "Network gateway IP(s).";
    ipRange = mkList "IP allocation range(s).";
    ipv6 = mkNullBool "Enable IPv6 networking.";
    internal = mkNullBool "Restrict external access from the network.";
    disableDNS = mkNullBool "Disable the Podman DNS plugin on this network.";
    dns = mkList "Custom DNS servers for this network.";
    ipamDriver = mkNullStr "IPAM driver.";
    interfaceName = mkNullStr "Host/bridge interface name.";
    options = mkList "Driver-specific network options.";
    label = mkKv "Network labels.";
    podmanArgs = mkList "Extra arguments passed to podman network create.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "network";
  };

  volumeSectionOptions = {
    volumeName = mkNullStr "Explicit volume name.";
    device = mkNullStr "Device or host path to mount.";
    type = mkNullStr "Filesystem type for the volume.";
    options = mkNullStr "Mount options for the volume.";
    driver = mkNullStr "Volume driver.";
    image = mkNullStr "Image source when driver=image.";
    user = mkNullScalar "Owner UID for the volume.";
    group = mkNullScalar "Owner GID for the volume.";
    copy = mkNullBool "Copy data from image on first mount.";
    label = mkKv "Volume labels.";
    podmanArgs = mkList "Extra arguments passed to podman volume create.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "volume";
  };

  podSectionOptions = {
    podName = mkNullStr "Explicit pod name.";
    publishPort = mkList "Port mappings for the pod.";
    network = mkList "Networks or .network units to connect.";
    networkAlias = mkList "Network aliases for the pod.";
    ip = mkNullStr "Static IPv4 address.";
    ip6 = mkNullStr "Static IPv6 address.";
    hostname = mkNullStr "Pod hostname.";
    dns = mkList "Custom DNS servers.";
    dnsOption = mkList "Custom DNS options.";
    dnsSearch = mkList "Custom DNS search domains.";
    volume = mkList "Shared volumes mounted in the pod.";
    userNs = mkNullStr "User namespace mode for the pod.";
    uidMap = mkList "UID mappings.";
    gidMap = mkList "GID mappings.";
    subUidMap = mkNullStr "SubUID mapping name.";
    subGidMap = mkNullStr "SubGID mapping name.";
    addHost = mkList "Extra /etc/hosts entries (host:ip).";
    shmSize = mkNullStr "Size of /dev/shm.";
    podmanArgs = mkList "Extra arguments passed to podman pod create.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "pod";
  };

  kubeSectionOptions = {
    yaml = mkNullStr "Path to Kubernetes YAML file.";
    autoUpdate = mkOpt (lib.types.nullOr (
      lib.types.enum [
        "registry"
        "local"
      ]
    )) null "Podman auto-update policy.";
    configMap = mkPathList "Paths to Kubernetes ConfigMap YAML files.";
    network = mkList "Networks or .network units to connect.";
    publishPort = mkList "Additional port mappings.";
    userNs = mkNullStr "User namespace mode.";
    logDriver = mkNullStr "Logging driver.";
    exitCodePropagation = mkNullStr "Exit code propagation mode.";
    kubeDownForce = mkNullBool "Force removal when stopping kube play.";
    setWorkingDirectory = mkNullStr "Working directory setting (yaml or path).";
    podmanArgs = mkList "Extra arguments passed to podman kube play.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "kube";
  };

  imageSectionOptions = {
    image = mkNullStr "Container image reference to pull.";
    imageTag = mkNullStr "Local image tag name.";
    allTags = mkNullBool "Pull all tags for the image.";
    arch = mkNullStr "Target CPU architecture.";
    os = mkNullStr "Target OS.";
    variant = mkNullStr "Target CPU architecture variant.";
    authFile = mkNullStr "Path to registry authentication file.";
    certDir = mkNullStr "Path to TLS certificate directory.";
    creds = mkNullStr "Registry credentials (username[:password]).";
    decryptionKey = mkNullStr "Decryption key for encrypted images.";
    tlsVerify = mkNullBool "Verify TLS certificates when pulling.";
    podmanArgs = mkList "Extra arguments passed to podman image pull.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "image";
  };

  buildSectionOptions = {
    file = mkNullStr "Path to Containerfile/Dockerfile.";
    imageTag = mkList "Image tag(s) for the built image.";
    setWorkingDirectory = mkNullStr "Build context directory.";
    arch = mkNullStr "Target CPU architecture.";
    target = mkNullStr "Target build stage.";
    annotation = mkKv "Image annotations.";
    authFile = mkNullStr "Path to registry authentication file.";
    dns = mkList "Custom DNS servers.";
    dnsOption = mkList "Custom DNS options.";
    dnsSearch = mkList "Custom DNS search domains.";
    environment = mkKv "Build environment variables.";
    forceRM = mkNullBool "Always remove intermediate containers.";
    groupAdd = mkList "Additional groups.";
    label = mkKv "Image labels.";
    network = mkNullStr "Network mode during build.";
    pull = mkNullStr "Image pull policy during build.";
    retry = mkNullInt "Number of times to retry pull/push.";
    retryDelay = mkNullStr "Delay between retries.";
    secret = mkList "Secrets exposed during build.";
    tlsVerify = mkNullBool "Verify TLS certificates.";
    variant = mkNullStr "Target CPU architecture variant.";
    volume = mkList "Volumes mounted during build.";
    podmanArgs = mkList "Extra arguments passed to podman build.";
    globalArgs = mkList "Extra global arguments passed to podman.";
    extraConfig = mkExtraConfig "build";
  };

  mkTypedUnitType =
    primaryKey: primaryOptions:
    lib.types.either lib.types.str (
      lib.types.submodule {
        options = {
          unit = unitSectionOptions;
          ${primaryKey} = primaryOptions;
          service = serviceSectionOptions;
          install = installSectionOptions;
          quadlet = quadletSectionOptions;
          extraSections = mkOpt unitAttrType { } "Additional custom INI sections for this Quadlet unit.";
          rawConfig = mkOpt (lib.types.nullOr lib.types.lines) null "Raw INI lines appended to the generated Quadlet unit.";
        };
      }
    );

  quadletTypes = {
    containers = {
      ext = "container";
      options = containerSectionOptions;
    };
    networks = {
      ext = "network";
      options = networkSectionOptions;
    };
    volumes = {
      ext = "volume";
      options = volumeSectionOptions;
    };
    pods = {
      ext = "pod";
      options = podSectionOptions;
    };
    kube = {
      ext = "kube";
      options = kubeSectionOptions;
    };
    images = {
      ext = "image";
      options = imageSectionOptions;
    };
    builds = {
      ext = "build";
      options = buildSectionOptions;
    };
  };

  mkUnitOption =
    spec:
    lib.mkOption {
      type = lib.types.attrsOf (mkTypedUnitType spec.ext spec.options);
      default = { };
      description = "Quadlet .${spec.ext} units keyed by base name (without .${spec.ext}), as typed Nix submodules or raw INI strings.";
    };

  collectUnits =
    svc:
    let
      typedUnits = lib.concatMapAttrs (
        attr: spec:
        lib.mapAttrs' (
          unitName: unit:
          lib.nameValuePair "${unitName}.${spec.ext}" {
            primarySection = spec.ext;
            inherit unit;
          }
        ) svc.${attr}
      ) quadletTypes;
      extraUnits = lib.mapAttrs (
        _: unit: {
          primarySection = null;
          inherit unit;
        }
      ) svc.extraFiles;
    in
    typedUnits // extraUnits;

  renderValue = v: if builtins.isBool v then lib.boolToString v else toString v;

  renderEntry =
    key: val:
    if val == null || val == [ ] || val == { } then
      [ ]
    else if builtins.isAttrs val then
      lib.mapAttrsToList (k: v: "${toPascal key}=${k}=${renderValue v}") val
    else if builtins.isList val then
      map (v: "${toPascal key}=${renderValue v}") val
    else
      [ "${toPascal key}=${renderValue val}" ];

  renderSection =
    primarySection: section: entries:
    let
      extra = entries.extraConfig or { };
      base = builtins.removeAttrs entries [ "extraConfig" ];
      merged = base // extra;
      lines = lib.concatLists (lib.mapAttrsToList renderEntry merged);
    in
    if lines == [ ] && section != primarySection then
      null
    else
      lib.concatStringsSep "\n" ([ "[${toPascal section}]" ] ++ lines);

  renderUnit =
    primarySection: unit:
    if builtins.isString unit then
      unit
    else if primarySection == null then
      (lib.concatStringsSep "\n\n" (
        lib.filter (s: s != null) (lib.mapAttrsToList (renderSection null) unit)
      ))
      + "\n"
    else
      let
        orderedSections = [
          "unit"
          primarySection
          "service"
          "install"
          "quadlet"
        ];
        renderedOrdered = lib.filter (s: s != null) (
          map (sec: renderSection primarySection sec unit.${sec}) orderedSections
        );
        renderedExtra = lib.filter (s: s != null) (
          lib.mapAttrsToList (renderSection primarySection) unit.extraSections
        );
        body = lib.concatStringsSep "\n\n" (renderedOrdered ++ renderedExtra);
        rawSuffix =
          if unit.rawConfig != null && unit.rawConfig != "" then
            "\n\n" + lib.removeSuffix "\n" unit.rawConfig
          else
            "";
      in
      body + rawSuffix + "\n";

  mkQuadletDir =
    name: svc:
    let
      rawDir = pkgs.linkFarm "quadlet-${name}-raw" (
        lib.mapAttrsToList (unitName: entry: {
          name = unitName;
          path = pkgs.writeText "${name}-${lib.replaceStrings [ "/" ] [ "-" ] unitName}" (
            renderUnit entry.primarySection entry.unit
          );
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

  rootlessUsersCfg = config.virtualisation.podman.rootlessUsers;
  enabledRootlessUsers = lib.filterAttrs (_: u: u.enable) rootlessUsersCfg;
  autoUpdateRootlessUsers = lib.filterAttrs (_: u: u.autoUpdate.enable) enabledRootlessUsers;
  autoPruneRootlessUsers = lib.filterAttrs (_: u: u.autoPrune.enable) enabledRootlessUsers;

  autoUpdateFlags =
    auCfg:
    [ "--rollback=${lib.boolToString auCfg.rollback}" ]
    ++ auCfg.flags;

  autoPruneFlags =
    apCfg:
    lib.optional apCfg.all "--all"
    ++ lib.optional apCfg.volumes "--volumes"
    ++ lib.optional (apCfg.until != null) "--filter=until=${apCfg.until}"
    ++ apCfg.flags;

  mkAutoUpdateOptions = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to enable periodic podman auto-update for this user.";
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

  mkAutoPruneOptions = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to enable periodic podman system prune for this user.";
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

  mkAutoUpdateService =
    {
      userName,
      uid ? null,
      auCfg,
    }:
    {
      description = "Podman auto-update for rootless user ${userName}";
      requires = lib.optionals (uid != null) [ "user@${toString uid}.service" ];
      after =
        (if uid != null then [ "user@${toString uid}.service" ] else [ "systemd-logind.service" ])
        ++ [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig.Type = "oneshot";
      script = ''
        exec ${pkgs.systemd}/bin/systemd-run \
          --user \
          --machine=${lib.escapeShellArg "${userName}@.host"} \
          --wait \
          --collect \
          --pipe \
          --service-type=oneshot \
          --description=${lib.escapeShellArg "Podman auto-update for ${userName}"} \
          ${lib.escapeShellArg (lib.getExe pkgs.podman)} \
          auto-update ${lib.escapeShellArgs (autoUpdateFlags auCfg)}
      '';
    };

  mkAutoPruneService =
    {
      userName,
      uid ? null,
      apCfg,
    }:
    {
      description = "Podman system prune for rootless user ${userName}";
      requires = lib.optionals (uid != null) [ "user@${toString uid}.service" ];
      after =
        if uid != null then [ "user@${toString uid}.service" ] else [ "systemd-logind.service" ];
      serviceConfig.Type = "oneshot";
      script = ''
        exec ${pkgs.systemd}/bin/systemd-run \
          --user \
          --machine=${lib.escapeShellArg "${userName}@.host"} \
          --wait \
          --collect \
          --pipe \
          --service-type=oneshot \
          --description=${lib.escapeShellArg "Podman system prune for ${userName}"} \
          ${lib.escapeShellArg (lib.getExe pkgs.podman)} \
          system prune --force ${lib.escapeShellArgs (autoPruneFlags apCfg)}
      '';
    };

  mkMaintenanceTimer =
    {
      description,
      timerCfg,
    }:
    {
      inherit description;
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = timerCfg.dates;
        RandomizedDelaySec = timerCfg.randomizedDelaySec;
        Persistent = timerCfg.persistent;
      };
    };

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

            containers = mkUnitOption quadletTypes.containers;
            networks = mkUnitOption quadletTypes.networks;
            volumes = mkUnitOption quadletTypes.volumes;
            pods = mkUnitOption quadletTypes.pods;
            kube = mkUnitOption quadletTypes.kube;
            images = mkUnitOption quadletTypes.images;
            builds = mkUnitOption quadletTypes.builds;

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

            autoUpdate = mkAutoUpdateOptions;

            autoPrune = mkAutoPruneOptions;
          };
        }
      )
    );
    default = { };
    description = "Rootless Podman Quadlet services, each provisioned with an isolated nologin system user.";
  };

  options.virtualisation.podman.rootlessUsers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether to enable rootless Podman maintenance timers for this user.";
          };

          autoUpdate = mkAutoUpdateOptions;

          autoPrune = mkAutoPruneOptions;
        };
      }
    );
    default = { };
    description = "Per-user rootless Podman auto-update and auto-prune maintenance timers for existing users.";
  };

  config = lib.mkMerge [
    {
      _module.args.secrets = lib.mapAttrs (_: s: s.path) config.sops.secrets;
    }
    (lib.mkIf (enabledRootlessUsers != { }) {
      assertions =
        (lib.mapAttrsToList (name: _: {
          assertion =
            (config.users.users ? ${name})
            && (config.users.users.${name}.isNormalUser || config.users.users.${name}.isSystemUser);
          message = "virtualisation.podman.rootlessUsers.${name}: user '${name}' must exist in users.users.";
        }) enabledRootlessUsers)
        ++ (lib.mapAttrsToList (name: _: {
          assertion = !(enabledServices ? ${name});
          message = "virtualisation.podman.rootlessUsers.${name}: '${name}' is already managed by services.rootlessQuadlets.${name}.";
        }) enabledRootlessUsers);

      users.users = lib.mapAttrs (_: _: {
        linger = lib.mkDefault true;
      }) (lib.filterAttrs (_: u: u.autoUpdate.enable || u.autoPrune.enable) enabledRootlessUsers);

      systemd.services =
        (lib.mapAttrs' (
          name: u:
          lib.nameValuePair "podman-user-auto-update-${name}" (mkAutoUpdateService {
            userName = name;
            uid = config.users.users.${name}.uid or null;
            auCfg = u.autoUpdate;
          })
        ) autoUpdateRootlessUsers)
        // (lib.mapAttrs' (
          name: u:
          lib.nameValuePair "podman-user-auto-prune-${name}" (mkAutoPruneService {
            userName = name;
            uid = config.users.users.${name}.uid or null;
            apCfg = u.autoPrune;
          })
        ) autoPruneRootlessUsers);

      systemd.timers =
        (lib.mapAttrs' (
          name: u:
          lib.nameValuePair "podman-user-auto-update-${name}" (mkMaintenanceTimer {
            description = "Timer for Podman auto-update (${name})";
            timerCfg = u.autoUpdate;
          })
        ) autoUpdateRootlessUsers)
        // (lib.mapAttrs' (
          name: u:
          lib.nameValuePair "podman-user-auto-prune-${name}" (mkMaintenanceTimer {
            description = "Timer for Podman system prune (${name})";
            timerCfg = u.autoPrune;
          })
        ) autoPruneRootlessUsers);
    })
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
        lib.nameValuePair "quadlet-auto-update-${name}" (mkAutoUpdateService {
          userName = name;
          inherit (svc) uid;
          auCfg = svc.autoUpdate;
        })
      ) autoUpdateServices)
      // (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-prune-${name}" (mkAutoPruneService {
          userName = name;
          inherit (svc) uid;
          apCfg = svc.autoPrune;
        })
      ) autoPruneServices);

    systemd.timers =
      (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-update-${name}" (mkMaintenanceTimer {
          description = "Timer for Podman auto-update (${name})";
          timerCfg = svc.autoUpdate;
        })
      ) autoUpdateServices)
      // (lib.mapAttrs' (
        name: svc:
        lib.nameValuePair "quadlet-auto-prune-${name}" (mkMaintenanceTimer {
          description = "Timer for Podman system prune (${name})";
          timerCfg = svc.autoPrune;
        })
      ) autoPruneServices);
  })
  ];
}
