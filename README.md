# agentcad

A standalone Nix flake for [`agentcad`](https://github.com/jdilla1277/agentcad)
(Apache-2.0): a CLI CAD tool for AI agents that turns build123d scripts into
STEP files, PNG renders, mesh exports, and geometric metrics.

The package is a Python 3.12 virtualenv populated from **public PyPI wheels** —
`agentcad[mcp]`, `build123d`, `cadquery`, `cadquery-ocp`. Nothing here is
private, so a fresh clone evaluates with no credentials.

## Why a separate flake

`agentcad` has two consumers that must not build each other:

| Consumer | Uses it for |
| --- | --- |
| [`printing`](https://github.com/perstarkse/printing) | the CAD workspace and every CAD project template |
| `infra` (`perstarkse/infra`) | the stdio MCP server exposed to the `pi` agent |

`printing` used to take a `path:` input into the private `agent-tooling` repo,
which broke on any other machine and pulled a policy flake in to get one venv.
This repo is that package alone.

## Usage

```nix
inputs.agentcad.url = "github:perstarkse/agentcad";
inputs.agentcad.inputs.nixpkgs.follows = "nixpkgs";
```

`nixpkgs.follows` is required, not optional: the package must build against the
consumer's nixpkgs, or the venv pulls a second glibc/Python tree.

Then, per system:

```nix
inputs.agentcad.packages.${system}.agentcad
```

## Commands

```bash
nix build .#agentcad                      # the package (out + bin outputs)
nix build --no-link .#agentcad            # build, do not create ./result
nix eval .#packages.x86_64-linux.agentcad.drvPath
nix flake check                          # builds checks.x86_64-linux.{build,smoke}
nix fmt
```

## Outputs

`packages.x86_64-linux.agentcad` has two outputs:

- `out` — the venv itself (`bin/python`, `bin/agentcad`, `site-packages`). The
  MCP server is `${out}/bin/python -m agentcad.mcp`.
- `bin` — only the `agentcad` wrapper, so putting this package on a service
  `PATH` cannot shadow the system `python` with the venv interpreter.

`packages.x86_64-linux.default` is `agentcad`. Two checks cover it:
`checks.x86_64-linux.build` builds the package, and
`checks.x86_64-linux.smoke` runs `agentcad --help` and imports `agentcad.mcp`
and `build123d` from the venv — the import check is what catches a broken
PyPI resolution (e.g. an `mcp` 2.x that dropped `mcp.server.fastmcp`).

## Maintenance

`default.nix` is copied verbatim from `perstarkse/infra`
(`pkgs/agent/agentcad/default.nix`) so both consumers build the identical
derivation; keep them byte-identical when bumping.

- **Version** (`0.7.1`) trails upstream by one release on purpose: a new
  upstream release is held through the 7-day supply-chain window. Bump the
  version and the wheels hash in the same commit, then re-check
  `agentcad.mcp`'s tool surface.
- **`wheels` outputHash** pins the *resolved* PyPI set, and `pip download`
  resolves unpinned transitives at build time. When an unpinned dependency
  publishes, the build fails with a hash mismatch: that is drift, not a
  compromised mirror. Recompute the hash, record the date, and rebuild.

The wheels derivation is a fixed-output derivation, so it needs network once;
after that the store has it.
