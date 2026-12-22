{
  pkgs,
  billetLib,
}: let
  inherit (pkgs) lib;
  base = import ../examples/hello/application.nix {inherit pkgs;};
  make = extra:
    billetLib.mkBillet {
      inherit pkgs;
      modules = [(lib.recursiveUpdate base extra)];
    };
  app = pkgs.writeShellScriptBin "example" ''
    set -eu
    test "$(id -u)" = 42001
    test "$(id -g)" = 42002
    test "$PWD" = /state
    test "$1" = '$VALUE %n' && test -z "$2" || exit 1
    test "$VALUE" = '100% %i'
    test "$(cat /scratch/order)" = ab
    test -s /run/example-key
    test -r /run/example-key
    test "$(stat -c '%a %u %g' /state)" = "700 42001 42002"
    touch ready
    exec sleep infinity
  '';
  step = id: {
    inherit id;
    package = pkgs.bash;
    executable = "bin/bash";
    argv = ["-c" "printf ${id} >>/scratch/order"];
    timeoutSeconds = 3;
  };
  claim = {
    sizeBytes = 4096;
    driverClass = "local";
  };
  spec = {
    process = {
      package = app;
      executable = "bin/example";
      argv = ["$VALUE %n" ""];
      environment.VALUE = "100% %i";
      workingDirectory = "/state";
      user = "42001:42002";
    };
    initialization = {
      budgetSeconds = 6;
      steps = map step ["a" "b"];
    };
    restart.initialDelaySeconds = 3;
    network.publicEgress = false;
    secrets.key = {
      external = "agenix:key";
      target = "/run/example-key";
    };
    storage.state =
      claim
      // {
        mountPoint = "/state";
        lifecycle = "persistent";
      };
    storage.tmp =
      claim
      // {
        mountPoint = "/scratch";
        medium = "memory";
      };
    resources.cpuLimit = 255;
    shutdown = {
      stopGracePeriodSeconds = 8;
      stopSignal = "SIGINT";
    };
    probes.readiness = {
      type = "exec";
      command = {
        package = pkgs.coreutils;
        executable = "bin/true";
      };
    };
  };
  hello = make spec;
  opts = {
    userNames.hello = "worker-user";
    groupNames.hello = "worker-group";
    unitNames.hello = "example-host";
    restartPreventExitStatus.hello = [2];
    secretSources."agenix:key" = "/run/host-key";
  };
  host = hello.nixos opts;
  failing = (make {
    identity.name = "bad-config";
    process = {
      package = pkgs.bash;
      executable = "bin/bash";
      argv = ["-c" "if test -s /run/example-key || test -r /run/host-key; then exit 1; fi; exit 2"];
      user = "42003:42004";
    };
  }).nixos {restartPreventExitStatus.bad-config = [2];};
  shared = user: options:
    (billetLib.mkBilletBundle {
      inherit pkgs;
      billets = lib.genAttrs ["one" "two"] (name:
        make {
          identity.name = name;
          process.user = user;
        });
    }).nixos
    options;
  same = {
    one = "shared";
    two = "shared";
  };
  cfg = host.module.systemd.services.example-host.serviceConfig;
  fields = map (d: d.field) host.capabilityReport.diagnostics;
  refused = result: !result.capabilityReport.canRender && !(builtins.tryEval result.module).success;
  bundle = billetLib.mkBilletBundle {
    inherit pkgs;
    billets = {
      inherit hello;
      peer = make {identity.name = "peer";};
    };
  };
in {
  "billet:nixos" =
    assert (bundle.nixos opts).module.systemd.services ? example-host;
    assert refused (bundle.nixos (lib.recursiveUpdate opts {unitNames.peer = "example-host";}));
    assert refused ((make {process.user = "invalid";}).nixos {});
    assert host.module.users.users.worker-user.uid == 42001 && cfg.User == "worker-user";
    assert host.module.users.users.worker-user.group == "worker-group";
    assert host.module.users.groups.worker-group.gid == 42002 && cfg.Group == "worker-group";
    assert refused (shared "65534:65534" {});
    assert (shared "65534:65534" {allowSharedUsers = true;}).capabilityReport.canRender;
    assert refused (shared "42001:42002" {
      userNames = same;
      groupNames = same;
    });
    assert (shared "42001:42002" {
      userNames = same;
      groupNames = same;
      allowSharedUsers = true;
    }).capabilityReport.canRender;
    assert refused (hello.nixos (opts // {userNames.hello = "root";}));
    assert refused ((billetLib.mkBilletBundle {
      inherit pkgs;
      billets = {
        inherit hello;
        peer = make {
          identity.name = "peer";
          process.user = "42005:42006";
        };
      };
    }).nixos (lib.recursiveUpdate opts {userNames.peer = "worker-user";}));
    assert lib.any (d: d.severity == "warning" && d.field == "services.hello.process.user") ((make {}).nixos {}).capabilityReport.diagnostics;
    assert lib.any (d: d.severity == "warning" && lib.hasInfix "StartLimitBurst" d.reason && lib.hasInfix "StartLimitIntervalSec" d.reason) host.capabilityReport.diagnostics;
    assert cfg.CPUQuota == "25.5%" && cfg.MemoryMax == "67108864";
    assert cfg.TimeoutStopSec == "8s" && cfg.KillSignal == "SIGINT";
    assert cfg.Restart == "on-failure" && cfg.RestartSec == "3s" && cfg.RestartPreventExitStatus == "2";
    assert ((make {restart.enabled = false;}).nixos {}).module.systemd.services.hello.serviceConfig.Restart == "no";
    assert builtins.length cfg.ExecStartPre == 2 && lib.all (s: lib.hasInfix ''/bin/timeout" "--signal=KILL" "3s"'' s) cfg.ExecStartPre;
    assert cfg.TimeoutStartSec == "30s" && cfg.PrivateNetwork && cfg.RestrictAddressFamilies == "AF_UNIX";
    assert refused (hello.nixos {});
    assert refused (hello.nixos (opts // {secretSources."agenix:key" = "relative";}));
    assert refused ((make {
        secrets.key = {
          mode = "environment";
          target = "KEY";
          external = "agenix:key";
        };
      }).nixos
      opts);
    assert lib.all (field: builtins.elem "services.hello.${field}" fields) ["probes.readiness" "resources.cpuRequest" "resources.memoryRequest" "storage.state.sizeBytes" "restart"];
      pkgs.runCommand "billet-nixos" {
        passthru.bloomery = [
          "BILLET-IR-NIXOS-001"
          "BILLET-IR-NIXOS-002"
          "BILLET-IR-NIXOS-003"
          "BILLET-IR-NIXOS-004"
          "BILLET-IR-NIXOS-005"
          "BILLET-IR-NIXOS-006"
          "BILLET-IR-NIXOS-007"
          "BILLET-IR-NIXOS-008"
          "BILLET-IR-NIXOS-009"
          "BILLET-IR-NIXOS-010"
          "BILLET-IR-NIXOS-011"
          "BILLET-IR-NIXOS-012"
          "BILLET-IR-NIXOS-013"
          "BILLET-IR-NIXOS-014"
          "BILLET-IR-NIXOS-015"
          "BILLET-IR-NIXOS-016"
          "BILLET-IR-NIXOS-017"
          "BILLET-IR-NIXOS-018"
          "BILLET-IR-NIXOS-019"
          "BILLET-IR-NIXOS-020"
          "BILLET-IR-NIXOS-021"
          "BILLET-IR-NIXOS-033"
          "BILLET-IR-NIXOS-034"
          "BILLET-IR-NIXOS-035"
          "BILLET-IR-NIXOS-036"
          "BILLET-IR-NIXOS-037"
          "BILLET-IR-NIXOS-038"
          "BILLET-IR-NIXOS-039"
          "BILLET-IR-NIXOS-040"
          "BILLET-IR-NIXOS-041"
          "BILLET-IR-NIXOS-042"
        ];
      } ''touch "$out"'';
  "billet:nixos-boot" = pkgs.testers.runNixOSTest {
    name = "billet-nixos";
    passthru.bloomery = [
      "BILLET-IR-NIXOS-022"
      "BILLET-IR-NIXOS-023"
      "BILLET-IR-NIXOS-024"
      "BILLET-IR-NIXOS-025"
      "BILLET-IR-NIXOS-026"
      "BILLET-IR-NIXOS-027"
      "BILLET-IR-NIXOS-028"
      "BILLET-IR-NIXOS-029"
      "BILLET-IR-NIXOS-030"
      "BILLET-IR-NIXOS-031"
      "BILLET-IR-NIXOS-032"
      "BILLET-IR-NIXOS-043"
      "BILLET-IR-NIXOS-044"
      "BILLET-IR-NIXOS-045"
      "BILLET-IR-NIXOS-046"
    ];
    nodes.machine = {
      imports = [host.module failing.module];
      systemd.tmpfiles.rules = ["C /run/host-key 0400 worker-user worker-group - /etc/machine-id"];
    };
    testScript = ''
      machine.wait_for_unit("example-host.service")
      machine.wait_until_succeeds("test -f /var/lib/billet-example-host.state/ready")
      assert machine.succeed("stat -c '%a %u %g' /var/lib/billet-example-host.state").strip() == "700 42001 42002"
      machine.succeed("systemctl restart bad-config.service")
      machine.wait_until_succeeds("systemctl is-failed bad-config.service")
      machine.succeed("test $(systemctl show -p ExecMainStatus --value bad-config.service) = 2")
      machine.succeed("test $(systemctl show -p NRestarts --value bad-config.service) = 0")

    '';
  };
}
