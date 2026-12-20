# lib.alerts.check: the PromQL of a configuration's alert rules (config.homelab.grafana.alerting.groups), through
# promtool, as Prometheus rules of the same expressions and `for`. The LogQL ones go through lib.logs.queries
{
  self,
  inputs,
  lib,
}:
let
  inherit (inputs) nixpkgs homelab-shared;
in
{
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
      name ? "promql",
    }:
    let
      groups = lib.mapAttrsToList (group: g: {
        name = group;
        rules = lib.concatLists (
          lib.mapAttrsToList (
            rule: r:
            map (q: {
              alert = "${group}-${rule}";
              inherit (q.model) expr;
              inherit (r) for;
            }) (lib.filter (q: q.datasourceUid == self.lib.grafana.mimirUid) r.data)
          ) g.rules
        );
      }) (self.lib.entries.enabled (config.homelab.grafana.alerting.groups or { }));
      rules = pkgs.writeText "rules.json" (
        builtins.toJSON { groups = lib.filter (g: g.rules != [ ]) groups; }
      );
    in
    pkgs.runCommand "check-${name}" { nativeBuildInputs = [ pkgs.prometheus.cli ]; } ''
      cp ${rules} rules.yaml
      promtool check rules --lint=all --lint-fatal rules.yaml
      touch $out
    '';
}
