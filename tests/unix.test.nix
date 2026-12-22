{
  pkgs,
  billetLib,
}: let
  inherit (pkgs) lib;
  base = import ../examples/hello/application.nix {inherit pkgs;};
  make = name: user: args: extra:
    billetLib.mkBillet {
      inherit pkgs;
      modules = [
        (lib.recursiveUpdate (lib.recursiveUpdate base {
            identity = {inherit name;};
            process = {
              inherit user;
              package = pkgs.python3;
              executable = "bin/python3";
              argv = args;
            };
          })
          extra)
      ];
    };
  path = "/run/billet-socket-example/key.sock";
  endpoint = {
    inherit path;
    pathArg = "--listen";
    clientUidArg = "--uid";
    clientGidArg = "--gid";
  };
  link = {
    server = "server";
    endpoint = "key";
    pathArg = "--connect";
  };
  serverSpec = {
    network.unixSockets.key = endpoint;
    network.publicEgress = false;
    secrets.key = {
      external = "agenix:key";
      target = "/run/private-key";
    };
  };
  clientSpec.network.unixConnections.sign = link;
  serverArgs = [
    "-c"
    ''
      import os, socket, struct, sys, time
      _, flag, path, uidflag, uid, gidflag, gid = sys.argv
      assert (flag, uidflag, gidflag) == ("--listen", "--uid", "--gid")
      assert open("/run/private-key").read()
      try:
          socket.socket(socket.AF_INET)
      except OSError:
          pass
      else:
          raise AssertionError("unexpected IP socket")
      s = socket.socket(socket.AF_UNIX)
      if os.path.exists(path):
          os.unlink(path)
      s.bind(path)
      os.chmod(path, 0o660)
      s.listen()
      while True:
          c, _ = s.accept()
          with c:
              peer = c.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12)
              allowed = struct.unpack("3i", peer)[1:] == (int(uid), int(gid))
              c.sendall(b"ok" if allowed else b"denied")
    ''
  ];
  clientArgs = [
    "-c"
    ''
      import socket, sys, time
      assert sys.argv[1] == "--connect"
      try:
          open("/run/host-key")
      except PermissionError:
          pass
      else:
          raise AssertionError("unexpected secret access")
      try:
          assert not open("/run/private-key").read()
      except (FileNotFoundError, PermissionError):
          pass
      for _ in range(2400):
          try:
              c = socket.socket(socket.AF_UNIX)
              c.connect(sys.argv[2])
              break
          except (FileNotFoundError, ConnectionRefusedError):
              time.sleep(0.05)
      assert c.recv(2) == b"ok"
      open("/run/billet-web.result/ready", "w").close()
      time.sleep(600)
    ''
  ];
  serve = extra: make "server" "43001:43002" serverArgs (lib.recursiveUpdate serverSpec extra);
  connect = extra: make "client" "43003:43004" clientArgs (lib.recursiveUpdate clientSpec extra);
  server = serve {};
  client = connect {
    storage.result = {
      mountPoint = "/run/billet-web.result";
      medium = "memory";
      sizeBytes = 4096;
      driverClass = "local";
    };
  };
  bundle = billets: billetLib.mkBilletBundle {inherit pkgs billets;};
  pair = bundle {inherit client server;};
  options = {
    unitNames = {
      client = "web";
      server = "signer";
    };
    userNames = {
      client = "hammerworks";
      server = "hw-signer";
    };
    groupNames = {
      client = "hammerworks";
      server = "hw-signer";
    };
    socketGroups.server = {
      name = "hw-signer-clients";
      gid = 43007;
    };
    secretSources."agenix:key" = "/run/host-key";
  };
  host = pair.nixos options;
  rejectsGroup = socketGroups: field: let
    result = pair.nixos (options // {inherit socketGroups;});
  in
    !result.capabilityReport.canRender
    && !(builtins.tryEval result.module).success
    && lib.any (d: d.code == "InvalidUnixSocket" && d.severity == "error" && d.field == "socketGroups.server.${field}") result.capabilityReport.diagnostics;
  strict = (pair.nixos (options // {socketDependency = "requires";})).module.systemd.services;
  chain = bundle {
    inherit server;
    client = connect {network.unixSockets.next.path = "/run/billet-socket-next/key";};
    third = make "third" "43005:43006" [] {
      network.unixConnections.next = {
        server = "client";
        endpoint = "next";
      };
    };
  };
  units = host.module.systemd.services;
  reject = members: let b = bundle members; in !(builtins.tryEval b.validationCheck).success && !(builtins.tryEval (b.nixos {inherit (options) secretSources;}).module).success;
  bad = extra: !(builtins.tryEval (serve {network.unixSockets.key = extra;}).ir).success;
  named = report: !report.canRender && lib.any (d: d.severity == "error" && lib.hasSuffix "network.unixConnections.sign" d.field) report.diagnostics;
in {
  "billet:unix" =
    assert builtins.elem "unix-sockets" server.ir.requiredCapabilities;
    assert let plain = (make "plain" "43005:43006" [] {}).ir.network; in !(plain ? unixSockets || plain ? unixConnections);
    assert bad {path = "/run/billet-socket-a/../b";};
    assert bad {path = "/run/billet-socket-a/${lib.concatStrings (lib.replicate 100 "x")}";};
    assert bad {clientUidArg = "invalid";};
    assert reject {inherit client;};
    assert reject {
      inherit server;
      client = connect {network.unixConnections.sign.endpoint = "other";};
    };
    assert reject {
      inherit server client;
      second = make "second" "43005:43006" [] clientSpec;
    };
    assert reject {server = serve clientSpec;};
    assert reject {
      server = serve {
        network.unixConnections.back = {
          server = "client";
          endpoint = "back";
        };
      };
      client = connect {network.unixSockets.back.path = "/run/billet-socket-back/key";};
    };
    assert reject {
      server = serve {network.unixSockets.second.path = "/run/billet-socket-example/other";};
      client = connect {network.unixConnections.other = link // {endpoint = "second";};};
    };
    assert reject {
      inherit server;
      client = connect {process.user = "65534:65534";};
    };
    assert reject {
      inherit client;
      server = serve {secrets.key.target = path;};
    };
    assert lib.hasSuffix ''"--listen" "${path}" "--uid" "43003" "--gid" "43004"'' units.signer.serviceConfig.ExecStart;
    assert lib.hasSuffix ''"--connect" "${path}"'' units.web.serviceConfig.ExecStart;
    assert units.web.after == ["signer.service"] && units.web.wants == ["signer.service"] && !(units.web ? requires);
    assert strict.web.requires == ["signer.service"] && strict.web.after == ["signer.service"];
    assert units.signer.serviceConfig.Group == "hw-signer-clients" && host.module.users.groups.hw-signer-clients.gid == 43007;
    assert units.web.serviceConfig.SupplementaryGroups == ["hw-signer-clients"];
    assert !(pair.nixos (lib.recursiveUpdate options {socketGroups.server.gid = 43002;})).capabilityReport.canRender;
    assert !(pair.nixos (lib.recursiveUpdate options {socketGroups.server.name = "hammerworks";})).capabilityReport.canRender;
    assert rejectsGroup {} "gid";
    assert rejectsGroup {server.name = "hw-signer-clients";} "gid";
    assert lib.all (name:
      rejectsGroup {
        server = {
          inherit name;
          gid = 43007;
        };
      } "name") ["root" "wheel" "users" "nobody" "nogroup" "adm" "systemd-journal" "docker" "kvm" "input" "disk"];
    assert !(chain.nixos options).capabilityReport.canRender;
    assert lib.hasSuffix ''"--gid" "43008"'' (chain.nixos (lib.recursiveUpdate options {socketGroups.client.gid = 43008;})).module.systemd.services.signer.serviceConfig.ExecStart;
    assert reject {
      inherit client;
      server = serve {network.unixSockets.second.path = "/run/billet-socket-other/key";};
      second = make "second" "43005:43006" [] {network.unixConnections.other = link // {endpoint = "second";};};
    };
    assert !client.dockerCompose.capabilityReport.image.supported && !(builtins.tryEval client.ociImage).success;
    assert lib.any (d: d.field == "network.unixConnections.sign") client.dockerCompose.capabilityReport.image.diagnostics;
    assert lib.all (target: named pair.${target}.capabilityReport && !(builtins.tryEval pair.${target}.configuration).success) ["dockerCompose" "kubernetes" "microvm"];
      pkgs.runCommand "billet-unix" {
        passthru.bloomery = [
          "BILLET-IR-UNIX-001"
          "BILLET-IR-UNIX-002"
          "BILLET-IR-UNIX-003"
          "BILLET-IR-UNIX-004"
          "BILLET-IR-UNIX-005"
          "BILLET-IR-UNIX-006"
          "BILLET-IR-UNIX-007"
          "BILLET-IR-UNIX-008"
          "BILLET-IR-UNIX-009"
          "BILLET-IR-UNIX-010"
          "BILLET-IR-UNIX-011"
          "BILLET-IR-UNIX-012"
          "BILLET-IR-UNIX-013"
          "BILLET-IR-UNIX-014"
          "BILLET-IR-UNIX-015"
          "BILLET-IR-UNIX-016"
          "BILLET-IR-UNIX-017"
          "BILLET-IR-UNIX-018"
          "BILLET-IR-UNIX-019"
          "BILLET-IR-UNIX-020"
          "BILLET-IR-UNIX-021"
          "BILLET-IR-UNIX-022"
          "BILLET-IR-UNIX-026"
          "BILLET-IR-UNIX-027"
          "BILLET-IR-UNIX-028"
          "BILLET-IR-UNIX-029"
          "BILLET-IR-UNIX-030"
          "BILLET-IR-UNIX-031"
          "BILLET-IR-UNIX-032"
          "BILLET-IR-UNIX-033"
          "BILLET-IR-UNIX-034"
          "BILLET-IR-UNIX-043"
          "BILLET-IR-UNIX-044"
        ];
      } ''touch "$out"'';
  "billet:unix-boot" = pkgs.testers.runNixOSTest {
    name = "billet-unix";
    passthru.bloomery = [
      "BILLET-IR-UNIX-023"
      "BILLET-IR-UNIX-024"
      "BILLET-IR-UNIX-025"
      "BILLET-IR-UNIX-035"
      "BILLET-IR-UNIX-036"
      "BILLET-IR-UNIX-037"
      "BILLET-IR-UNIX-038"
      "BILLET-IR-UNIX-039"
      "BILLET-IR-UNIX-040"
      "BILLET-IR-UNIX-041"
      "BILLET-IR-UNIX-042"
    ];
    nodes.machine = {
      imports = [host.module];
      environment.systemPackages = [pkgs.python3];
      systemd.tmpfiles.rules = ["C /run/host-key 0400 hw-signer hw-signer - /etc/machine-id"];
    };
    testScript = ''
      machine.wait_for_unit("web.service")
      invocation = "systemctl show -p InvocationID --value web.service"
      before = machine.succeed(invocation)
      machine.wait_until_succeeds("test -f /run/billet-web.result/ready", timeout=60)
      machine.succeed("test $(stat -c %a:%U:%G /run/billet-socket-example) = 710:hw-signer:hw-signer-clients")
      machine.succeed("test $(stat -c %g ${path}) = 43007")
      probe = """python3 -c 'import socket; s=socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect("${path}"); print(s.recv(16))'"""
      assert "denied" in machine.succeed("setpriv --reuid=65534 --regid=43004 --groups=43007 " + probe)
      assert "PermissionError" in machine.fail("setpriv --reuid=65534 --regid=65534 --clear-groups " + probe + " 2>&1")
      machine.succeed("systemctl restart signer.service")
      assert machine.succeed(invocation) == before
      machine.succeed("su -s /bin/sh nobody -c 'test ! -x /run/billet-socket-example'")
    '';
  };
}
