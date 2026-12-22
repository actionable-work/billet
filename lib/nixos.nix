{
  pkgs,
  system,
  members,
  structureDiagnostics,
}: {
  unitNames ? {},
  userNames ? {},
  groupNames ? {},
  allowSharedUsers ? false,
  socketGroups ? {},
  socketDependency ? "wants",
  secretSources ? {},
  restartPreventExitStatus ? {},
}: let
  inherit (pkgs) lib;
  names = builtins.attrNames members;
  unit = name: unitNames.${name} or name;
  exclusions = name: restartPreventExitStatus.${name} or [];
  ids = name: lib.splitString ":" members.${name}.process.user;
  uid = name: builtins.head (ids name);
  gid = name: builtins.elemAt (ids name) 1;
  validId = x: builtins.match "[1-9][0-9]{0,9}" x != null && x != "65535" && builtins.fromJSON x < 4294967295;
  validPair = name: builtins.length (ids name) == 2 && lib.all validId (ids name);
  defaultUser = name: members.${name}.process.user == "65534:65534";
  dedicated = builtins.filter (name: validPair name && !defaultUser name) names;
  user = name:
    if defaultUser name
    then "nobody"
    else userNames.${name} or (unit name);
  group = name:
    if defaultUser name
    then "nogroup"
    else groupNames.${name} or (unit name);
  safeName = value: builtins.isString value && builtins.match "[a-z_][a-z0-9_-]{0,30}" value != null && !builtins.elem value ["root" "nobody" "nogroup"];
  unix = import ./unix.nix {inherit lib members socketGroups socketDependency safeName;};
  conflicts = name:
    lib.any (other:
      name
      != other
      && (
        (uid name == uid other && (!allowSharedUsers || user name != user other || group name != group other || gid name != gid other))
        || (uid name != uid other && (user name == user other || group name == group other || gid name == gid other))
      ))
    dedicated;
  duplicate = xs: builtins.length xs != builtins.length (lib.unique xs);
  safePath = p:
    builtins.isString p
    && builtins.match "/([a-zA-Z0-9_+.@-]+/)*[a-zA-Z0-9_+.@-]+" p != null
    && lib.all (part: part != "." && part != ".." && builtins.stringLength part <= 255) (lib.splitString "/" p)
    && builtins.stringLength p < 4096;
  source = s: secretSources.${s.external} or null;
  diagnostic = severity: field: reason: {
    inherit severity field reason;
    code = "NixosMapping";
    capability = "nixos";
  };
  error = diagnostic "error";
  inspect = name: ir: let
    inherit (ir) resources network process restart initialization;
    fail = condition: field: reason: lib.optional condition (error field reason);
    warn = condition: field: reason: lib.optional condition (diagnostic "warning" field reason);
    policy = field: warn true field "requires host policy";
    validCommand = cmd: safePath cmd.executable;
    duration = seconds: seconds <= 18446744073709;
    items =
      fail (!safeName (unit name)) "unitNames" "use a safe unit and account name"
      ++ fail (
        if defaultUser name
        then userNames ? ${name} || groupNames ? ${name}
        else !safeName (user name) || !safeName (group name)
      ) "process.user" "use safe account names only for dedicated IDs"
      ++ warn (defaultUser name) "process.user" "nobody is shared with other processes"
      ++ fail (!validPair name || (!defaultUser name && builtins.elem "65534" (ids name))) "process.user" "use a dedicated non-root numeric uid:gid or the default pair"
      ++ fail (!validCommand process) "process.executable" "unsupported systemd path"
      ++ fail (process.workingDirectory != "/" && !safePath process.workingDirectory) "process.workingDirectory" "unsupported systemd path"
      ++ fail (!builtins.isList (exclusions name) || !lib.all (x: builtins.isInt x && x > 0 && x < 256) (exclusions name)) "restartPreventExitStatus" "expected exit codes in 1..255"
      ++ fail (!duration ir.shutdown.stopGracePeriodSeconds) "shutdown.stopGracePeriodSeconds" "exceeds systemd range"
      ++ fail (!duration initialization.startupAllowanceSeconds) "initialization.startupAllowanceSeconds" "exceeds systemd range"
      ++ fail (!duration restart.initialDelaySeconds) "restart.initialDelaySeconds" "exceeds systemd range"
      ++ lib.concatMap (s: fail (!validCommand s) "initialization.steps.${s.id}.executable" "unsupported systemd path") initialization.steps
      ++ lib.concatLists (lib.mapAttrsToList (key: s:
          fail (s.mode != "file" || !s.required) "secrets.${key}.mode" "only required regular files are supported"
          ++ fail (!safePath (source s) || builtins.hasContext (source s) || lib.hasPrefix "/nix/store/" (source s)) "secrets.${key}.external" "supply an absolute runtime file string in secretSources"
          ++ fail (!safePath s.target) "secrets.${key}.target" "unsupported systemd path")
        ir.secrets)
      ++ lib.concatLists (lib.mapAttrsToList (key: s:
          fail (!safePath s.mountPoint || builtins.stringLength key > 200) "storage.${key}.mountPoint" "unsupported directory"
          ++ fail (s.lifecycle == "ephemeral" && s.medium != "memory") "storage.${key}.medium" "ephemeral disk is unsupported"
          ++ fail (s.accessMode != "readWriteOnce") "storage.${key}.accessMode" "only private writable claims are supported"
          ++ policy "storage.${key}.sizeBytes" ++ policy "storage.${key}.driverClass")
        ir.storage)
      ++ policy "resources.cpuRequest"
      ++ policy "resources.memoryRequest"
      ++ policy "rollout"
      ++ warn (resources.replicas
        != {
          min = 1;
          max = 1;
        }) "resources.replicas" "one unit per service"
      ++ warn (resources.targetMetric != null) "resources.targetMetric" "no autoscaling"
      ++ warn (resources.placement != []) "resources.placement" "host selects placement"
      ++ warn resources.strictSingleton "resources.strictSingleton" "no cross-host exclusion"
      ++ warn (initialization.steps != []) "initialization.budgetSeconds" "step timeouts and overall startup allowance only"
      ++ warn restart.enabled "restart" "on-failure approximates triggers; StartLimitBurst and StartLimitIntervalSec can stop retries. No durable retry cap, increasing backoff, jitter or ready reset"
      ++ lib.concatLists (lib.mapAttrsToList (phase: probe: warn (probe != null) "probes.${phase}" "host schedules probes") ir.probes)
      ++ warn (network.ports != {}) "network.ports" "host controls port exposure"
      ++ warn (network.privateConnections != []) "network.privateConnections" "host controls private links"
      ++ warn (network.egressRestrictions != []) "network.egressRestrictions" "host controls selective egress"
      ++ import ./consumer-bandwidth-diagnostics.nix {inherit lib;} network "NixosBandwidth"
      ++ warn (ir.requiredCapabilities != []) "requiredCapabilities" "host must verify admission requirements";
  in
    map (item: item // {field = "services.${name}.${item.field}";}) items;
  diagnostics =
    structureDiagnostics
    ++ unix.errors
    ++ lib.optionals (unix.errors == []) unix.mappingErrors
    ++ lib.optional (unix.errors == [] && unix.mappingErrors == [] && lib.any (name: (builtins.isString (group name) && builtins.hasAttr (group name) unix.groups) || builtins.elem (builtins.fromJSON (gid name)) unix.gids) dedicated) (error "socketGroups" "account collides with a socket group")
    ++ lib.optional (!lib.hasSuffix "-linux" system) (error "system" "NixOS requires Linux")
    ++ lib.optional (duplicate (map unit names)) (error "unitNames" "unit names must be unique")
    ++ lib.optional (lib.any conflicts dedicated || (!allowSharedUsers && lib.count defaultUser names > 1)) (error "process.user" "conflicting accounts or implicit user sharing")
    ++ lib.concatMap (key: lib.optional (!builtins.hasAttr key members) (error "services.${key}" "unknown member override")) (builtins.attrNames (unitNames // userNames // groupNames // restartPreventExitStatus))
    ++ lib.concatLists (lib.mapAttrsToList inspect members);
  errors = builtins.filter (item: item.severity == "error") diagnostics;
  canRender = errors == [];
  word = value: builtins.toJSON (builtins.replaceStrings ["%"] ["%%"] value);
  command = args: lib.concatMapStringsSep " " word args;
  bind = src: dst:
    if src == dst
    then src
    else "${src}:${dst}";
  service = name: let
    ir = members.${name};
    sockets = unix.service unit name;
    inherit (ir) process resources initialization shutdown restart;
    claims =
      lib.mapAttrsToList (key: s: let
        persistent = s.lifecycle == "persistent";
        directory = "billet-${unit name}.${key}";
        root =
          if persistent
          then "/var/lib"
          else "/run";
      in {
        inherit persistent directory;
        path = "${root}/${directory}";
        inherit (s) mountPoint;
      })
      ir.storage;
    directories = persistent: map (s: s.directory) (builtins.filter (s: s.persistent == persistent) claims);
  in
    sockets.ordering
    // {
      wantedBy = ["multi-user.target"];
      serviceConfig =
        sockets.settings
        // {
          Type = "exec";
          User = user name;
          Group = sockets.primaryGroup or (group name);
          ExecStart = command ([":${process.executable}"] ++ process.argv ++ sockets.argv);
          Environment = lib.mapAttrsToList (key: value: word "${key}=${value}") process.environment;
          WorkingDirectory = process.workingDirectory;
          ExecStartPre = map (s: command ([":${pkgs.coreutils}/bin/timeout" "--signal=KILL" "${toString s.timeoutSeconds}s" s.executable] ++ s.argv)) initialization.steps;
          TimeoutStartSec = "${toString initialization.startupAllowanceSeconds}s";
          StateDirectory = directories true;
          RuntimeDirectory = directories false;
          StateDirectoryMode = "0700";
          RuntimeDirectoryMode = "0700";
          BindPaths = map (s: bind s.path s.mountPoint) (builtins.filter (s: s.path != s.mountPoint) claims);
          BindReadOnlyPaths = map (s: bind (source s) s.target) (builtins.attrValues ir.secrets);
          KillMode = "control-group";
          KillSignal = shutdown.stopSignal;
          TimeoutStopSec =
            if shutdown.stopGracePeriodSeconds == 0
            then "1us"
            else "${toString shutdown.stopGracePeriodSeconds}s";
          Restart =
            if restart.enabled && restart.maxRetries > 0
            then "on-failure"
            else "no";
          RestartSec = "${toString restart.initialDelaySeconds}s";
          CPUQuota = "${toString (builtins.div resources.cpuLimit 10)}.${toString (lib.mod resources.cpuLimit 10)}%";
          CPUQuotaPeriodSec = "1s";
          MemoryMax = toString resources.memoryLimit;
        }
        // lib.optionalAttrs (exclusions name != []) {RestartPreventExitStatus = lib.concatMapStringsSep " " toString (exclusions name);}
        // lib.optionalAttrs (!ir.network.publicEgress) {
          PrivateNetwork = true;
          SystemCallArchitectures = "native";
          RestrictAddressFamilies = "AF_UNIX";
        };
    };
  byName = key: keys: f:
    builtins.listToAttrs (map (name: {
        name = key name;
        value = f name;
      })
      keys);
in {
  capabilityReport = {
    inherit system diagnostics canRender;
    requiredCapabilities = lib.sort builtins.lessThan (lib.unique (lib.concatMap (ir: ir.requiredCapabilities) (builtins.attrValues members)));
    target = "nixos";
    profile = "nixos-artifact-v1";
    mode = "artifact-only";
    schemaVersion = 1;
    rendererVersion = 1;
    profileVersion = 1;
  };
  module =
    if !canRender
    then throw ("billet: UnsupportedTarget nixos: " + lib.concatMapStringsSep "; " (d: "${d.field}: ${d.reason}") errors)
    else {
      users.users = byName user dedicated (name: {
        isSystemUser = true;
        group = group name;
        uid = builtins.fromJSON (uid name);
      });
      systemd.tmpfiles.rules = unix.rules user;
      users.groups = unix.groups // byName group dedicated (name: {gid = builtins.fromJSON (gid name);});
      systemd.services = byName unit names service;
    };
}
