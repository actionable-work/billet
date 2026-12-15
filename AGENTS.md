# Billet development

## Repository scope

Billet evaluates declared Nix modules into a canonical application IR and
generates artifacts from that IR. Target families are Docker images, Docker
Compose, Kubernetes, Nix microVM, render-only NixOS host modules, and
Hammerworks-native manifests. Bundle members can connect through private Unix
sockets. Work on an individual target only when requested.

In scope are IR normalization and validation, closure and image construction,
target-specific rendering and packaging, renderer diagnostics, artifact-only CLI
commands, and automated checks that validate artifacts with their consumers.
Carry declarative lifecycle and policy intent into the runtime-facing manifests
and preserve public reference metadata.

Runtime implementation is out of scope. The consuming runtime owns deployment,
reconciliation, application execution and supervision, readiness and health
decisions, restart, shutdown, rollout and rollback, admission, network and
resource enforcement, and resolving or delivering secret values. Avoid adding
controllers, runners, proxies, runtime state stores or deploy/control commands
here. Test fixtures may invoke the actual artifact consumer in isolation.

## Development workflow

Keep specification and design work in the Bloomery specs under
`tests/.bloomery/specs/BILLET/`. Write design, then bounded root PLAN.md, then
implementation. PLAN.md is an ignored local working file; never commit it.
Record progress and evidence in commit messages, not in files. `docs/` holds
user-facing documentation only; update it when public behavior changes. Write
fine-grained Bloomery requirements: one independently verifiable behavior per
record, with an explicit condition/outcome, source BI lineage, and a precise
owning design reference. Link automated records to tests that actually assert
the behavior; document the witness when a check covers several records. Prefer
executable qualification, including isolated Linux/Docker VM checks for live
behavior, over manual records. Use manual qualification only when no adequate
automated witness is available, and state that limitation explicitly. Keep
diagnostic smoke runs, static trace bindings and actually executed automated
qualification distinct. Do not use umbrella records or passing check counts as
substitutes for granular specifications. Preserve existing requirement IDs; add
atomic records without recycling or silently narrowing old IDs.

Preserve BI source IDs and public/private boundaries. Never pass secret values
to Nix; use runtime references only. One Billet has one primary application.

Use the relevant subflake's `nix develop --command <command> ...` for
development tools. Run Bloomery inside that environment with `bloomery sync`
after dependency/layout changes, `bloomery check`, and `nix flake check`. In
`tests` and `examples/catalog-report`, review yanked pins after sync and honor
`sync.cooldownDays` in each subflake's `.bloomery/config.toml`. Before changing
tests on a new system, run `bloomery check --init-durations --init-eval-costs`
and review the summaries with `bloomery check timings` and
`bloomery check timings --binaries`. Fix slow waits and regressions before
accepting baselines. CI runs `nix flake check --print-build-logs` at the root.
Locally, `./tests/ci.sh` checks the root and all subflakes and runs
`bloomery check --no-write` in `tests` and `examples/catalog-report`.

Run `nix fmt` from the repository root; it formats the whole checkout. Prefer
Bloomery CLI for spec records. Generate lock/health artifacts with their owning
tools. Investigate retained failures; do not substitute native Cargo checks. Use
`jj status` / `jj diff` to inspect changes. Stage task files for Git-backed Nix
source visibility. Keep adjacent work intact.

Use Conventional Commits, push a branch and open a pull request. Nobody pushes
`main`. Merge only through the Mergify queue after review and green CI with the
`queue:ready` label. Mergify automatically queues bot pull requests from
`deps/weekly-update` that change only lock files. Changes under `.github/` or to
the Mergify configuration also require `maintainer:approved`. Only a maintainer
adds that label.

Prefer Rust for repository tooling and acceptance harnesses. Use pinned
nix2container for container image construction; keep service evaluation in Nix.

Keep integration checks, fixtures and smoke app wiring in `tests/flake.nix`.
Keep Bloomery and Rust dependencies under the test and example subflakes.
