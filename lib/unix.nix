{
  lib,
  members,
  socketGroups ? {},
  socketDependency ? "wants",
  safeName ? (_: true),
}: let
  names = builtins.attrNames members;
  sockets = server: members.${server}.network.unixSockets or {};
  connections = client: members.${client}.network.unixConnections or {};
  servers = builtins.filter (name: sockets name != {}) names;
  config = server: socketGroups.${server} or {};
  group = server: (config server).name or "bs-${builtins.substring 0 24 (builtins.hashString "sha256" server)}";
  gid = server: (config server).gid or null;
  gids = map gid servers;
  reservedGroups = ["root" "wheel" "users" "nobody" "nogroup" "adm" "systemd-journal" "docker" "kvm" "input" "disk"];
  effectiveGid = client:
    if sockets client == {}
    then builtins.elemAt (pair client) 1
    else gid client;
  endpoints =
    lib.concatMap (server:
      lib.mapAttrsToList (endpoint: socket: let
        directory = builtins.dirOf socket.path;
      in {
        inherit server endpoint socket directory;
        group = group server;
        field = "services.${server}.network.unixSockets.${endpoint}";
      }) (sockets server))
    names;
  links =
    lib.concatMap (client:
      lib.mapAttrsToList (alias: link:
        link
        // {
          inherit client;
          field = "services.${client}.network.unixConnections.${alias}";
        }) (connections client))
    names;
  clients = ep: builtins.filter (link: link.server == ep.server && link.endpoint == ep.endpoint) links;
  outgoing = name: builtins.filter (link: link.client == name) links;
  incoming = name: builtins.filter (ep: ep.server == name) endpoints;
  depends = server: client: lib.any (link: link.server == server) (outgoing client);
  order = lib.toposort depends names;
  pair = name: lib.splitString ":" members.${name}.process.user;
  validId = x: builtins.match "[1-9][0-9]{0,9}" x != null && !builtins.elem x ["65534" "65535"] && builtins.fromJSON x < 4294967295;
  private = name: let
    ids = pair name;
  in
    builtins.length ids
    == 2
    && lib.all validId ids
    && lib.all (other: name == other || (builtins.head ids != builtins.head (pair other) && builtins.elemAt ids 1 != builtins.elemAt (pair other ++ [""]) 1)) names;
  fail = condition: field: reason:
    lib.optional condition {
      inherit field reason;
      code = "InvalidUnixSocket";
      severity = "error";
      capability = "unix-sockets";
    };
  shadows = directory: path: path == directory || lib.hasPrefix "${directory}/" path || lib.hasPrefix "${path}/" directory;
  paths = lib.concatMap (ir: map (s: s.mountPoint) (builtins.attrValues ir.storage) ++ map (s: s.target) (lib.filter (s: s.mode == "file") (builtins.attrValues ir.secrets))) (builtins.attrValues members);
  arg = flag: value: lib.optionals (flag != null) [flag value];
in {
  errors =
    lib.concatMap (
      link:
        fail (link.server == link.client) link.field "a socket requires a distinct server"
        ++ fail (!builtins.hasAttr link.endpoint (sockets link.server)) link.field "missing server or socket endpoint"
        ++ fail (!private link.client) link.field "client needs a dedicated numeric UID and GID"
    )
    links
    ++ lib.concatMap (
      ep:
        fail (builtins.length (clients ep) != 1) ep.field "expected exactly one client"
        ++ fail (!private ep.server) ep.field "server needs a dedicated numeric UID and GID"
        ++ fail (lib.count (other: ep.directory == other.directory) endpoints != 1) ep.field "socket directory is shared by endpoints"
        ++ fail (lib.any (shadows ep.directory) paths) ep.field "socket directory overlaps a secret or storage mount"
    )
    endpoints
    ++ lib.concatMap (
      server:
        fail (builtins.length (lib.unique (map (l: l.client) (builtins.filter (l: l.server == server) links))) > 1) "services.${server}.network.unixSockets" "one primary socket group requires a single client"
    )
    servers
    ++ fail (!builtins.elem socketDependency ["wants" "requires"]) "socketDependency" "expected wants or requires"
    ++ fail (lib.any (n: !builtins.elem n servers) (builtins.attrNames socketGroups)) "socketGroups" "unknown socket server"
    ++ lib.optional (links != [] && order ? cycle) {
      field = (builtins.head (outgoing (builtins.head order.cycle))).field;
      reason = "cyclic socket dependencies";
      severity = "error";
      code = "UnixSocketCycle";
      capability = "unix-sockets";
    };
  inherit gids;
  mappingErrors =
    lib.concatMap (server:
      (
        if builtins.elem (group server) reservedGroups
        then fail true "socketGroups.${server}.name" "reserved host group name"
        else fail (!safeName (group server) || lib.count (n: group n == group server) servers > 1) "socketGroups.${server}.name" "expected a unique safe group name"
      )
      ++ fail (!builtins.isInt (gid server) || !validId (toString (gid server)) || lib.count (x: x == gid server) gids > 1) "socketGroups.${server}.gid" "a unique dedicated numeric GID is required")
    servers;
  groups = builtins.listToAttrs (map (server: {
      name = group server;
      value = {gid = gid server;};
    })
    servers);
  rules = user: map (ep: "d ${ep.directory} 0710 ${user ep.server} ${ep.group} -") endpoints;
  service = unit: name: let
    servers = lib.unique (map (link: "${unit link.server}.service") (outgoing name));
    shared = lib.unique (map (link: group link.server) (outgoing name));
  in
    lib.optionalAttrs (incoming name != []) {primaryGroup = group name;}
    // {
      argv =
        lib.concatMap (ep: let
          client = (builtins.head (clients ep)).client;
          ids = pair client;
          inherit (ep) socket;
        in
          arg socket.pathArg socket.path ++ arg socket.clientUidArg (builtins.head ids) ++ arg socket.clientGidArg (toString (effectiveGid client))) (incoming name)
        ++ lib.concatMap (link: arg link.pathArg (sockets link.server).${link.endpoint}.path) (outgoing name);
      ordering = lib.optionalAttrs (servers != []) {
        ${socketDependency} = servers;
        after = servers;
      };
      settings = lib.optionalAttrs (shared != []) {SupplementaryGroups = shared;};
    };
}
