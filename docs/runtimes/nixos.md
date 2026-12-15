# NixOS host

Call `nixos` on a Billet or a bundle. Only your host evaluates NixOS. For a
member named `worker`, import the returned module like this.

```nix
{
  imports = [
    (application.nixos {
      unitNames.worker = "queue-worker";
      userNames.worker = "worker-user";
      groupNames.worker = "worker-group";
      restartPreventExitStatus.worker = [ 2 ];
      secretSources."agenix:key" = "/run/agenix/key";
    }).module
  ];
}
```

All maps default to empty. Keys for unit names, account names and exit codes are
canonical member names. Unit names default to member names. Dedicated user and
group names each default to the unit name. Use up to 31 lowercase letters,
digits, underscores or hyphens starting with a letter or underscore. Reserve the
unit and selected account names and numeric IDs on the host. Give each service a
distinct non-root `process.user` such as `"42001:42002"`. The default pair uses
the shared nobody and nogroup accounts. This produces a warning. Repeated UIDs
block a bundle unless you explicitly set `allowSharedUsers = true` and use
identical account names and IDs. Shared users lose UID isolation. Socket
participants always need unique IDs.

The host must supply regular files before startup and grant read access only to
the intended UID. Map every required file reference to an absolute string
outside the store. Billet renders read-only bind mounts at the secret targets.
Restart units after replacing source files. Environment and optional secrets are
unsupported.

Private writable persistent disk and ephemeral memory claims use
`/var/lib/billet-<unit>.<claim>` and `/run/billet-<unit>.<claim>` respectively,
bound at their mount points. Renaming the unit changes the backing directory.
Provide other working directories on the host. Use normalized paths without
whitespace or systemd escapes.

For files the application manages itself, such as signing keys, declare
persistent storage. Have the operator provision the backing directory with mode
0700 and the service UID as owner, and install the keys there. The service can
then update them. Keep key material outside Nix. Use secret references for files
that only need read access.

When adding `ProtectSystem=strict` through
`systemd.services.<unit>.serviceConfig`, include writable state mount points and
the server's socket directory in `ReadWritePaths`. Systemd already exempts its
managed state backing directories.

Units start at multi-user. Ordered initialization commands run with individual
timeouts under the overall startup allowance. The stop signal goes to the
control group with the declared grace (one microsecond for zero). Enabled
retries with positive budget use on-failure and a constant `RestartSec` from
`restart.initialDelaySeconds`. Systemd can stop restarting a failing service
when starts exceed `StartLimitBurst` within `StartLimitIntervalSec`. The example
prevents automatic restart on exit 2. CPUQuota uses 100% per 1000 millicores and
MemoryMax uses bytes. Disabling public egress isolates the network namespace and
allows only Unix socket creation.

Inspect `(application.nixos options).capabilityReport` before importing. Errors
block rendering. Warnings identify host responsibilities including reservations,
quotas, placement, replicas, probe handling, durable retry limits, rollout and
selective network policy. Review them against the original IR.

## Private Unix sockets

Declare an endpoint on one bundle member and a dependency on another. These
fragments belong in the respective application modules.

```nix
# Member "signer"
{
  process.user = "43001:43002";
  network.publicEgress = false;
  network.unixSockets.sign = {
    path = "/run/billet-socket-sign/api.sock";
    pathArg = "--listen";
    clientUidArg = "--allowed-uid";
    clientGidArg = "--allowed-gid";
  };
}
```

```nix
# Member "web"
{
  process.user = "43003:43004";
  network.unixConnections.signing = {
    server = "signer";
    endpoint = "sign";
    pathArg = "--connect";
  };
}
```

Import `(bundle.nixos options).module`. The renderer appends the path,
`--allowed-uid 43003` and `--allowed-gid 43004` to the server command and
`--connect /run/billet-socket-sign/api.sock` to the client command. Each
optional flag takes a separate argv word as its value. Omit the flag to omit
both words. Server endpoints precede client dependencies, each in attribute name
order. Unit overrides leave member references unchanged.

Each endpoint requires exactly one client and its own directory under `/run`
named `billet-socket-NAME`. Use letters, digits, underscores and hyphens in NAME
and a simple filename. The full path must fit in 107 bytes. Use distinct
dedicated UIDs and GIDs. All endpoints on a server must serve the same client.
The host creates each directory with mode 0710, owned by the server user and the
socket group. The server process runs with the socket group as its primary group
so sockets inherit it. If the server relies on group permissions to read a file,
give the file the socket group and grant group read access. The client unit
gains supplementary membership in that group.

Reserve a dedicated numeric `socketGroups.<server>.gid` for every server. The
group name defaults to a generated name. To choose your own, pass host options
like these.

```nix
{
  userNames = { web = "hammerworks"; signer = "hw-signer"; };
  groupNames = { web = "hammerworks"; signer = "hw-signer"; };
  socketGroups.signer = { name = "hw-signer-clients"; gid = 43007; };
}
```

Reserve both the name and GID on the host. Billet rejects reserved names such as
`wheel` and `docker`. If a client also serves sockets, `clientGidArg` passes its
socket GID.

The server must clean up stale sockets, bind the pathname, allow group writes to
the socket (for example mode 0660), and check peer credentials itself. Keep
secret files private to the server UID.

By default the client uses `Wants` and `After`, so it can start if the server
fails and survives server restarts. Set `socketDependency = "requires"` on the
host render for `Requires` and `After` throughout the bundle. Explicit server
restarts and stops then propagate to the client. With Type=exec the client may
need to retry until the server listens. Socket declarations require a complete
NixOS bundle. OCI, Compose, Kubernetes and microVM artifacts reject them with
the declaration name.
