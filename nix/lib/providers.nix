# lib.providers.check: the workloads of a configuration with the contracts of `providers` and none of their
# implementations. Fails where one of them is present, where a host exporter is set up for Alloy, where
# lib.checks.manifests of shared fails on the manifests, or where anything Alloy would scrape is deployed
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
  # shared's fixture and k3s, and the contracts of `providers`, homepage's from shared
  check =
    {
      pkgs,
      modules ? [ ],
      # The `inputs` of the modules, which host files import from: those of the caller, with its own flake under its
      # input name (`inputs // { homelab-media = self; }`)
      inputs ? { },
      # Contracts of which the machine has no implementation
      providers ? [
        "alloy"
        "grafana"
        "homepage"
        "loki"
        "mimir"
      ],
      # A whole machine's NixOS configuration in place of the modules
      config ?
        (nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [
            homelab-shared.nixosModules.k3s
            homelab-shared.lib.checks.fixture
            { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
          ]
          ++ map (
            p:
            if p == "homepage" then
              homelab-shared.nixosModules.homepage-contract
            else
              self.nixosModules."${p}-contract"
          ) providers
          ++ modules;
        }).config,
      name ? "without-providers",
    }:
    let
      present = lib.filter (p: config.homelab.${p}.present) providers;
      nodeTargets = self.lib.entries.enabled config.homelab.alloy.nodeTargets;
    in
    assert lib.assertMsg (present == [ ]) "Present without an implementation: ${toString present}";
    assert lib.assertMsg (
      nodeTargets == { }
    ) "Host exporters without Alloy: ${toString (lib.attrNames nodeTargets)}";
    pkgs.runCommand "check-${name}"
      {
        nativeBuildInputs = [ pkgs.yq-go ];
        manifests = homelab-shared.lib.checks.manifests {
          inherit pkgs config;
          name = "${name}-manifests";
        };
      }
      ''
        # The cert-manager release serves its metrics whether or not anything scrapes them
        scraped=$(yq e -N '(.items[]? // .)
          | select(.kind == "ServiceMonitor" or .kind == "PodMonitor"
            or (.kind == "Service" and ([.spec.ports[]? | select(.name // "" | test("metrics"))] | length > 0))
            or ([.. | select(tag == "!!map") | select(has("image") and (.name | tag == "!!str"))
              | select(.name | test("exporter"))] | length > 0))
          | select(.metadata.namespace != "cert-manager")
          | (.metadata.namespace // "") + "/" + .kind + "/" + .metadata.name' ${config.homelab.cluster.payload}/*.yaml)
        if [[ -n $scraped ]]; then
          printf "Deployed for Alloy to scrape:\n%s\n" "$scraped" >&2
          exit 1
        fi
        touch $out
      '';
}
