# Bloomery integration

[Bloomery](https://github.com/actionable-work/bloomery) builds Rust workspaces
with Nix. Its `mkFlake` accepts a `billets` function, so services built from
your workspace can be published as Billets alongside the packages.

## Flake

Add Billet and Bloomery as sibling inputs:

<!-- doctest: bloomery-flake -->

```nix
{
  inputs = {
    billet = {
      url = "github:actionable-work/billet";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    bloomery.url = "github:actionable-work/bloomery";
    nixpkgs.follows = "bloomery/nixpkgs";
  };

  outputs = { billet, bloomery, nixpkgs, ... }:
    bloomery.mkFlake {
      inherit nixpkgs;
      root = ./.;
      billets = import ./billets.nix { billetLib = billet.lib; };
    };
}
```

## Billet definitions

The `billets` function receives `{ pkgs, packages }` for each system, where
`packages` holds the workspace packages that Bloomery builds. It returns a named
set of Billets and bundles:

<!-- doctest: bloomery-billets -->

```nix
# billets.nix
{ billetLib }: { pkgs, packages }: let
  catalog = billetLib.mkBillet {
    inherit pkgs;
    modules = [{
      identity = { name = "catalog"; version = packages.catalog.version; };
      process = { package = packages.catalog; executable = "bin/catalog"; };
      network.ports.http = { port = 8080; protocol = "http"; };
      resources = {
        cpuRequest = 100; cpuLimit = 1000;
        memoryRequest = 16777216; memoryLimit = 67108864;
      };
    }];
  };
in {
  inherit catalog;
  stack = billetLib.mkBilletBundle {
    inherit pkgs;
    billets = { inherit catalog; };
  };
}
```

## What Bloomery publishes

For each configured system, Bloomery:

- exposes each entry at `billets.<system>.<name>`, and
- registers each entry's `validationCheck` as the check
  `billet:<name>:validate`.

`nix flake check` and `bloomery check` then validate every definition without
building images:

<!-- doctest: skip runs in a reader's Bloomery workspace; tests/ci.sh runs it in the catalog-report example -->

```sh
nix develop --command bloomery check
```

The catalog-report example also checks for slow waits and yanked crates and
tracks test duration and Nix evaluation cost. Run
`nix develop --command bloomery sync` after manifest changes to refresh the lock
and yank snapshot. The seven-day cooldown applies to dependency updates. Use
`nix develop --command bloomery check --no-write` to verify the checked-in
baselines as CI does.

Build an artifact for an entry, such as the bundle's Compose project:

<!-- doctest: bloomery-build -->

```sh
nix build .#billets.x86_64-linux.stack.dockerCompose.bundle
```

See the [catalog-report example](../examples/catalog-report) for a complete
workspace with two services.
