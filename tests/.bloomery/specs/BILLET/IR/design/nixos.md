# NixOS host rendering

## Artifact

A single definition and a bundle expose the same nixos function. It returns an
importable module and a capability report without evaluating the host. Key unit
names and restart exclusions by canonical member name. Reject unsafe or
duplicate unit names, invalid identities, non-Linux members and conflicting
account allocations before exposing the module. Use nobody and nogroup for the
default pair. Host administrators reserve all other account names and IDs.

## Service

Start a Type=exec unit at multi-user with literal arguments, environment and
working directory. Use the declared UID. Use the declared GID except for Unix
socket servers, which run with the socket GID (UNIX-027). Bound ordered
ExecStartPre commands with timeout and set the overall start allowance. Map CPU
millicores to tenths of a percent and memory bytes to MemoryMax. Signal the
control group with the declared grace (one microsecond for zero). Approximate
enabled retries by on-failure and initial delay, respecting per-unit excluded
exit codes. Restrict a service without public egress to Unix sockets in a
private network.

## Files

Use private StateDirectory for persistent disk and RuntimeDirectory for
ephemeral memory, binding to declared destinations. Set mode 0700 on both. The
persistent directory belongs to the service UID and process group. The service
checks mode, UID and GID with stat at the mount point before signaling ready.
The boot VM then checks the same fields on the host directory (044–046). Bind
required regular secret files read-only from absolute runtime paths indexed by
external reference. Never read them. Reject missing or unsafe sources and
unsupported delivery or storage modes. The host owns file permissions.

## Diagnostics

Report fields left to the consumer, including resource requests, scaling,
rollout, probes, network policies, storage quotas and class, durable retry
semantics and explicit capabilities. Errors prevent module access. The nixos
check inspects the rendered options and rejection paths. The nixos-boot VM
imports the module and checks live process and file behavior.

## Witnesses

The option check exercises the selected unit and refusals (001–003), native
service properties (004–014), refused secret modes and sources (015–017) and
warning fields (018–021). In the boot check, reaching the active unit
proves 022. The marker under the state directory requires matching id output
(023, 024), both argv words (025), the literal variable (026), the current
directory (027), ordered scratch contents (028, 030), writable state (029) and a
readable file at the delivery path (031). An independent failing unit
verifies 032.

## Accounts

Resolve userNames and groupNames independently by member, defaulting to the unit
for dedicated accounts. Preserve numeric account IDs. Reserve nobody and nogroup
for the default pair and warn on that shared identity. Reject duplicate UIDs
unless allowSharedUsers explicitly permits identical account mappings. Reject
unsafe names and conflicting allocations even with consent. Sharing removes UID
isolation. A socket server overrides the process group as described in the Unix
host design, leaving the account intact.

## Host policy

Name StartLimitBurst and StartLimitIntervalSec in the restart warning.
RestartSec uses initialDelaySeconds. Operators may populate private writable
0700 persistent storage for service-managed keys and must allow writable paths
under strict filesystem hardening. File binds are scoped to the consuming unit.
The option check compares account mappings, sharing diagnostics, restart delay
and warning. The VM checks a second unit cannot read the first bind target while
the owner reads the file.
