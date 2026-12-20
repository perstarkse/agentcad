{
  description = "agentcad — CLI CAD tool for AI agents, packaged from public PyPI wheels";

  # One input, deliberately. Both consumers (`infra`, `printing`) set
  # `inputs.agentcad.inputs.nixpkgs.follows = "nixpkgs"`, so this pin only
  # decides what `nix build .#agentcad` uses in a standalone checkout.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = {
    self,
    nixpkgs,
  }: let
    systems = ["x86_64-linux"];
    forAllSystems = nixpkgs.lib.genAttrs systems;
    perSystem = system: let
      pkgs = import nixpkgs {inherit system;};
      agentcad = pkgs.callPackage ./default.nix {};
    in {
      packages = {
        inherit agentcad;
        default = agentcad;
      };
      checks = {
        build = agentcad;
        smoke = pkgs.runCommandLocal "check-agentcad-smoke" {nativeBuildInputs = [agentcad];} ''
          agentcad --help | grep -q '^Usage: agentcad'
          ${agentcad}/bin/python -c 'import agentcad.mcp; print("mcp import ok")'
          ${agentcad}/bin/python -c 'import build123d; print("build123d import ok")'
          touch $out
        '';
      };
      formatter = pkgs.alejandra;
    };
  in {
    packages = forAllSystems (system: (perSystem system).packages);
    checks = forAllSystems (system: (perSystem system).checks);
    formatter = forAllSystems (system: (perSystem system).formatter);
  };
}
