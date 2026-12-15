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
identical account names and IDs. Shared users lose UID isolation.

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
`systemd.services.<unit>.serviceConfig`, include writable state mount points in
`ReadWritePaths`. Systemd already exempts its managed state backing directories.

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
