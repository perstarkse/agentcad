{
  lib,
  stdenv,
  pkgs,
}:
# agentcad — CLI CAD tool for AI agents.
#
# agentcad, build123d, cadquery, and the OCP bindings are absent from nixpkgs,
# so the package is a Python 3.12 venv populated from PyPI wheels.
#
# Network in Nix sandboxes is only available to fixed-output derivations, so
# `wheels` prefetches the full resolved dependency tree (agentcad[sdist-or-wheel]
# + build123d + cadquery + cadquery-ocp + mcp extras) once as a FOD; the venv
# build then installs strictly offline. The wheels outputHash pins the exact
# resolved set, which makes the result reproducible.
#
# Upstream is jdilla1277/agentcad (Apache-2.0). It ships no Nix flake and
# nixpkgs does not package it (checked 2026-11-12), so vendoring has no exit
# condition.
#
# Bump `version` with the wheels hash in the same commit and re-check
# `agentcad.mcp`'s tool surface.
#
# The wheels outputHash pins today's resolved PyPI set. When an unpinned
# transitive dependency publishes, the next build fails with a hash mismatch
# that is drift, not a compromised mirror: recompute it and record the date.
#
# Outputs:
#   - out: the venv itself (python, agentcad, site-packages). Used as the
#     stdio `command` for the MCP server (`${out}/bin/python -m agentcad.mcp`).
#   - bin: only the `agentcad` wrapper, so adding this package to a service
#     PATH never shadows the system `python` with the venv interpreter.
let
  py = pkgs.python312;
  version = "0.8.4";

  # Runtime shared libraries the OCP (OpenCascade) bindings link but that
  # pip wheels do not bundle: libstdc++ (gcc), libGL (libglvnd), libX11 /
  # libXrender (xorg), expat, and zlib. They are embedded into the venv's
  # .so files via patchelf below so the venv works with no LD_LIBRARY_PATH —
  # the MCP server (`python -m agentcad.mcp`), the CLI console script, and
  # the forked daemon (`Popen([sys.executable, ...])`) all spawn the raw
  # interpreter, and a wrapped `bin/python` would not cover the daemon.
  runtimeLibs = lib.makeLibraryPath [
    stdenv.cc.cc.lib
    pkgs.libglvnd
    pkgs.libx11
    pkgs.libxrender
    pkgs.expat
    pkgs.zlib
    # GLX provider for OCP's software (contextNoAccel) offscreen renderer; the
    # preview / render / diff PNG paths dlopen libGLX_mesa at runtime.
    pkgs.mesa
  ];

  wheels = stdenv.mkDerivation {
    pname = "agentcad-wheels";
    inherit version;
    nativeBuildInputs = [py py.pkgs.pip py.pkgs.wheel];
    phases = ["installPhase"];
    buildPhase = "true";
    installPhase = ''
      ${py}/bin/python -m venv --copies "$TMPDIR/wheels-venv"
      # Pin mcp<2.0: the published agentcad 0.4.0 wheel leaves `mcp` unpinned
      # (>=1.0.0) but its MCP server imports `mcp.server.fastmcp`, which was
      # removed in mcp 2.0; without the pin the venv installs a broken server.
      # Pin the OCP bridge pair too: ocp_gordon 0.3.1 / cadquery_ocp_proxy 8.x
      # resolve against an OCP that no longer exposes `OCP.collections`, which
      # build123d 0.10 imports at load time (`agentcad-smoke` catches it).
      "$TMPDIR/wheels-venv/bin/python" -m pip download \
        --no-cache-dir --only-binary :all: --dest "$out" \
        'agentcad[mcp]==${version}' 'mcp>=1.0.0,<2.0' \
        'ocp_gordon==0.2.2' 'cadquery_ocp_proxy==7.9.3.1.1'
    '';
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    # Re-pinned 2026-11-11 when the package moved into infra: the fleet builds
    # from nixpkgs 26.05 (pip 25.3) instead of the tooling flake's unstable
    # snapshot (pip 26.1.2), and the two resolvers pick a different set from
    # PyPI. Re-pinned again 2026-11-17 after three unpinned transitive deps
    # published (`numpy` 2.5.4 -> 2.5.5, `pydantic-settings` 2.16.2 -> 2.16.3,
    # `python-multipart` 0.0.33 -> 0.0.34); the nightly run of that date failed
    # with a hash mismatch before any target was touched. Re-pinned 2026-12-05
    # for agentcad 0.8.4. Re-pinned 2026-12-08 for the 26.11 bump: its pip
    # resolves a different wheel set than 26.05's. Re-pinned 2026-12-17 after
    # PyPI drift changed the resolved closure again; the 2026-12-17 nightly
    # stopped at `build makemake` with a hash mismatch before any target was
    # touched, and hold-retry reproduced it on the held lock. Re-pinned again
    # 2026-12-19 after further PyPI drift; the 13:08 run stopped at build
    # makemake. Re-pinned again 2026-12-20 after the printing switch hit a
    # mismatch before building. The wheel set is whatever PyPI serves at build
    # time, so the hash still decays on the next unpinned publication:
    # recompute it and record the date per `docs/operations/version-pins.md`.
    outputHash = "sha256-qn+tc2R2jp4GVFkoeTBtek25E3w9j8eOaS3ydUc0LKI=";
    meta = {
      description = "Prefetched agentcad[mcp] wheel closure from PyPI";
      license = lib.licenses.asl20;
      platforms = lib.platforms.linux;
    };
  };
in
  stdenv.mkDerivation {
    pname = "agentcad";
    inherit version;

    outputs = ["out" "bin"];

    nativeBuildInputs = [py py.pkgs.pip py.pkgs.wheel pkgs.patchelf];
    buildInputs = [
      stdenv.cc.cc.lib
      pkgs.libglvnd
      pkgs.libx11
      pkgs.libxrender
      pkgs.expat
      pkgs.zlib
      pkgs.mesa
    ];

    # No source to unpack; everything happens in installPhase.
    phases = ["installPhase"];

    installPhase = ''
      runHook preInstall

      ${py}/bin/python -m venv --copies "$out"
      "$out/bin/python" -m pip install --no-cache-dir --no-index \
        --find-links ${wheels} 'agentcad[mcp]==${version}' 'mcp>=1.0.0,<2.0'
      "$out/bin/agentcad" --help >/dev/null

      # Embed the runtime lib search path into every compiled extension so OCP
      # loads without LD_LIBRARY_PATH (see runtimeLibs above). --add-rpath keeps
      # the wheel's own $ORIGIN RUNPATH entries (auditwheel-style bundled libs
      # under cadquery_ocp.libs / vtk.libs / scipy.libs). The glob must be *.so*:
      # the bundled libs are versioned (libTKOpenGl-*.so.7.8.1, *.so.0.0.0) and
      # do not end in .so. A plain $ORIGIN entry is added first so bundled libs
      # that ship with no RUNPATH at all (e.g. libgfortran) can still find their
      # siblings in the same .libs directory.
      for so in $(find "$out/lib/python3.12/site-packages" -name '*.so*' -type f); do
        patchelf --add-rpath "\$ORIGIN" "$so"
        patchelf --add-rpath "${runtimeLibs}" "$so"
      done

      mkdir -p "$bin/bin"
      cat > "$bin/bin/agentcad" <<EOF
      #!${stdenv.shell}
      exec "$out/bin/agentcad" "\$@"
      EOF
      chmod +x "$bin/bin/agentcad"

      runHook postInstall
    '';

    meta = {
      description = "CLI CAD tool for AI agents: build123d scripts to STEP, renders, mesh, and metrics";
      homepage = "https://github.com/jdilla1277/agentcad";
      license = lib.licenses.asl20;
      platforms = lib.platforms.linux;
      mainProgram = "agentcad";
    };
  }
