{lib}: ir:
lib.concatMap (key:
    lib.mapAttrsToList (name: _: {
      code = "UnsupportedUnixSocket";
      field = "network.${key}.${name}";
      reason = "private Unix sockets require the NixOS host bundle";
      capability = "unix-sockets";
      severity = "error";
    }) (ir.network.${key} or {})) ["unixSockets" "unixConnections"]
