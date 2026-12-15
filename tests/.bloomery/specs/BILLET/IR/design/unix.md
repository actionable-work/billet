# Private Unix connections

## Declaration

Optional named network.unixSockets and network.unixConnections maps derive
unix-sockets capability. Omit empty maps to preserve legacy canonical bytes. The
server owns a normalized /run/billet-socket-NAME/FILE pathname within Linux's
107 byte payload. Reserve the directory exclusively. Each endpoint selects
optional pathArg, clientUidArg and clientGidArg flags. A client names the server
and endpoint and can request a pathArg. Flags take one argument. Reject invalid
identifiers, unsafe paths and non-option flags.

## Resolution

Resolve exactly one client per endpoint inside the bundle. Reject missing peers,
unknown endpoints, duplicate directories, self links, order cycles, overlapping
delivery paths and shared or nonnumeric participant identities. Keep resolved
values out of canonical bytes. Append flag and value pairs in sorted endpoint
order (path, client UID, client GID), then client alias order (path). Each value
is a separate argv word.

## Host

Allocate one socket group per server. Reject different clients across its
endpoints. Use socketGroups keyed by server for an optional name and a mandatory
dedicated numeric GID. Reject collisions and reserved host groups (root, wheel,
users, nobody, nogroup, adm, systemd-journal, docker, kvm, input, disk). Create
0710 directories owned by the server user and socket group. Set the server
process primary group to this group for socket inheritance and grant the client
supplementary membership. For a client that also serves, pass its socket GID as
its effective GID. Servers manage stale paths, permissions and peer
authentication. Always use After. Wants replaces the unconditional dependency in
UNIX-018 by default. Retain UNIX-018 for explicit socketDependency = "requires".
Explicit server stops and restarts then propagate to the client. Clients handle
listener races. Refuse socket declarations on OCI, Compose, Kubernetes and
microVM targets by field name.

## Witnesses

The unix check covers canonical metadata, invalid graphs, resolved options and
named refusals. The unix-boot VM exchanges a message only after checking
SO_PEERCRED against both resolved IDs. The client verifies it cannot read the
server file. The VM also checks that an unrelated UID cannot traverse.

The assertion check verifies capability and absent maps (001–002), invalid
declarations (003–005), rejected bundle validation and rendering (006–013), argv
suffixes and unit edges (014–018) and target diagnostics (019–022). The VM
client marker requires matching peer credentials (023) and a failed file read
(024). The outside-user traversal check covers 025.

The option check compares both dependency strengths, account and group settings,
and rejected allocations. The VM inspects directory and socket stat, attempts a
connection without group access, and checks an explicit rejection for an
unauthorized UID with socket access. The client probes both file paths.
Restarting the server must leave the running client's invocation unchanged.

The option check verifies field diagnostics for absent socket GIDs (043) and
each reserved name with a valid GID (044).
