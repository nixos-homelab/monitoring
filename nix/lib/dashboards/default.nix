# lib.grafana.check: the dashboards of a configuration (config.homelab.grafana.dashboards) against the JSON schemas of
# the Grafana Foundation SDK, pinned in .github/workflows/pins.yaml
{
  self,
  inputs,
  lib,
}:
let
  inherit (inputs) nixpkgs homelab-shared;
  ref =
    (homelab-shared.lib.pins.refs ../../../.github/workflows/pins.yaml)
    ."grafana/grafana-foundation-sdk";
  # `src`, `key` and `unlocked` of lib.pins.locked of shared, for the flake to register `unlocked` with lock-images
  schemas =
    pkgs:
    homelab-shared.lib.pins.locked ../../../.github/pins.lock "grafana-foundation-sdk-jsonschema" ref (
      hash:
      pkgs.fetchFromGitHub {
        owner = "grafana";
        repo = "grafana-foundation-sdk";
        rev = ref;
        sparseCheckout = [ "jsonschema" ];
        inherit hash;
      }
    );
in
{
  inherit schemas;
  # In another homelab repo: `check { inherit pkgs; modules = lib.attrValues self.nixosModules; }`. The machine has
  # shared's fixture and k3s, and of this flake Alloy and Grafana
  check =
    {
      pkgs,
      modules ? [ ],
      # The `inputs` of the modules, which host files import from: those of the caller, with its own flake under its
      # input name (`inputs // { homelab-media = self; }`)
      inputs ? { },
      # A whole machine's NixOS configuration in place of the modules
      config ?
        (nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [
            homelab-shared.nixosModules.k3s
            self.nixosModules.alloy
            self.nixosModules.grafana
            homelab-shared.lib.checks.fixture
            { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
          ]
          ++ modules;
        }).config,
      name ? "dashboards",
    }:
    let
      dashboards = pkgs.linkFarm "dashboards" (
        lib.mapAttrsToList (n: d: {
          name = "${n}.json";
          path =
            if builtins.isAttrs d.dashboard then
              pkgs.writeText "${n}.json" (builtins.toJSON d.dashboard)
            else
              d.dashboard;
        }) (config.homelab.grafana.dashboards or { })
      );
    in
    pkgs.runCommand "check-${name}"
      {
        nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.jsonschema ])) ];
      }
      ''
        shopt -s nullglob
        python3 ${./check.py} ${(schemas pkgs).src}/jsonschema ${dashboards}/*.json
        touch $out
      '';
}
