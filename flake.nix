{
  description = "NixOS Homelab Monitoring Workloads";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    homelab-shared = {
      url = "github:nixos-homelab/shared";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-monitoring.follows = "";
      inputs.import-tree.follows = "import-tree";
    };
    homelab-storage = {
      url = "github:nixos-homelab/storage";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-shared.follows = "homelab-shared";
      inputs.homelab-monitoring.follows = "";
      inputs.docs.follows = "docs";
      inputs.import-tree.follows = "import-tree";
    };
    # The option the MCP server of Grafana goes into
    homelab-development = {
      url = "github:nixos-homelab/development";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-shared.follows = "homelab-shared";
      inputs.homelab-storage.follows = "homelab-storage";
      inputs.homelab-monitoring.follows = "";
      inputs.docs.follows = "docs";
      inputs.import-tree.follows = "import-tree";
    };
    docs = {
      url = "github:andsens/nix-docs";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };
  outputs =
    {
      systems,
      flake-parts,
      nixpkgs,
      ...
    }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (
      {
        config,
        self,
        inputs,
        lib,
        ...
      }:
      let
        features = lib.attrValues config.homelab.features;
      in
      {
        imports = [
          ./nix/features.nix
          (inputs.import-tree ./nix/modules)
        ];
        systems = import systems;
        flake = {
          lib = {
            # The `enable` of the contracts' entries, and the entries switched on
            entries = import ./nix/lib/entries.nix { inherit lib; };
            # The log pipeline of a configuration on its examples
            logs = import ./nix/lib/logs { inherit self inputs lib; };
            # Dashboard builders for homelab.grafana.dashboards
            grafana = import ./nix/lib/grafana.nix { inherit lib; };
            # The PromQL of the alert rules through promtool
            alerts = import ./nix/lib/alerts.nix { inherit self lib; };
            # Screenshots of dashboards on generated samples, for working on their layout
            screenshots = import ./nix/lib/screenshots { inherit self inputs lib; };
          };
        };
        perSystem =
          {
            config,
            pkgs,
            lib,
            ...
          }:
          let
            # k3s for the fixture, and cert-manager for the issuers it sets up, which no workload of this flake uses
            # Dead once the fixture of shared no longer sets the issuers of cert-manager
            shared = [
              inputs.homelab-shared.nixosModules.k3s
              inputs.homelab-shared.nixosModules.cert-manager
              { homelab.cert-manager.enable = false; }
            ];
            # Every module of this flake on, with the check dashboard as the home dashboard
            everything = {
              imports = [
                inputs.homelab-storage.nixosModules.postgresql
                inputs.homelab-shared.nixosModules.homepage
              ];
              homelab = {
                postgresql.enable = true;
                alloy.enable = true;
                grafana.enable = true;
                loki.enable = true;
                mimir.enable = true;
                node-exporter.enable = true;
                smartctl-exporter.enable = true;
                systemd-exporter.enable = true;
                zfs-exporter.enable = true;
                homepage.enable = true;
                kube-state-metrics.enable = true;
                # A board through every builder, as the home dashboard
                grafana.homeDashboard = "check";
                grafana.dashboards.check.dashboard = import ./nix/checks/dashboard.nix {
                  inherit (self.lib) grafana;
                };
                # Rules through the builder for both datasources and a contact point notified of critical alerts;
                # the check drops the last rule and expects the prune to delete it
                grafana.alerting = import ./nix/checks/alerting.nix { inherit (self.lib) grafana; };
              };
            };
            manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              modules = features ++ [ everything ];
            };
            # The same machine, for its dashboards
            machine = inputs.nixpkgs.lib.nixosSystem {
              modules =
                shared
                ++ features
                ++ [
                  inputs.homelab-shared.lib.checks.fixture
                  { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                  everything
                ];
            };
          in
          {
            # One lock node per homelab repo
            checks.flake-lock = inputs.homelab-shared.lib.checks.flakeLock {
              inherit pkgs;
              lockFile = ./flake.lock;
            };
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            checks.manifests = manifests;
            # The workloads of this flake with the homepage contract and not its implementation, with Alloy off and the
            # rest on; storage's PostgreSQL, which Grafana asserts on, is in. The manifests as `manifests` checks them,
            # neither homepage nor Alloy present, no host exporter, nothing deployed for Alloy to scrape
            checks.without-providers =
              let
                providers = [
                  "alloy"
                  "homepage"
                ];
                inherit
                  (inputs.nixpkgs.lib.nixosSystem {
                    modules =
                      shared
                      ++ features
                      ++ [ inputs.homelab-storage.nixosModules.postgresql ]
                      ++ [
                        inputs.homelab-shared.nixosModules.homepage-contract
                        inputs.homelab-shared.lib.checks.fixture
                        { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                        {
                          homelab = {
                            postgresql.enable = true;
                            grafana.enable = true;
                            loki.enable = true;
                            mimir.enable = true;
                            kube-state-metrics.enable = true;
                            node-exporter.enable = true;
                            smartctl-exporter.enable = true;
                            systemd-exporter.enable = true;
                            zfs-exporter.enable = true;
                          };
                        }
                      ];
                  })
                  config
                  ;
                present = lib.filter (p: config.homelab.${p}.present) providers;
                nodeTargets = self.lib.entries.enabled config.homelab.alloy.nodeTargets;
              in
              assert lib.assertMsg (present == [ ]) "Present without an implementation: ${toString present}";
              assert lib.assertMsg (
                nodeTargets == { }
              ) "Host exporters without Alloy: ${toString (lib.attrNames nodeTargets)}";
              pkgs.runCommand "without-providers"
                {
                  nativeBuildInputs = [ pkgs.yq-go ];
                  manifests = inputs.homelab-shared.lib.checks.manifests {
                    inherit pkgs config;
                    name = "without-providers";
                  };
                }
                ''
                  # The cert-manager release serves its metrics whether or not anything scrapes them
                  scraped=$(yq e -N '(.items[]? // .)
                    | select(.kind == "ServiceMonitor" or .kind == "PodMonitor"
                      or (.kind == "Service" and ([.spec.ports[]? | select(.name // "" | test("metrics"))] | length > 0))
                      or ([.. | select(tag == "!!map") | select(has("image") and (.name | tag == "!!str"))
                        | select(.name | test("exporter"))] | length > 0))
                    | (.metadata.namespace // "") + "/" + .kind + "/" + .metadata.name' ${config.homelab.cluster.payload}/*.yaml \
                    | grep -v '^cert-manager/' || true)
                  if [[ -n $scraped ]]; then
                    printf "Deployed for Alloy to scrape:\n%s\n" "$scraped" >&2
                    exit 1
                  fi
                  touch $out
                '';
            # The parsers of this flake's sources on their examples, through the pinned Alloy and Loki
            checks.logs = self.lib.logs.check {
              inherit pkgs;
              inherit (machine) config;
            };
            # nix build .#screenshots.<dashboard>[.<scenario>]; legacyPackages, as the renders nest
            legacyPackages.screenshots = self.lib.screenshots.forDashboards {
              inherit pkgs;
              inherit (machine.config.homelab.grafana) dashboards;
            };
            # The pinned Grafana on the payload the manifests check rendered
            checks.grafana = import ./nix/checks/grafana.nix {
              inherit pkgs;
              image =
                (inputs.homelab-shared.lib.images.pinned pkgs ./nix/modules/grafana/Dockerfile)."grafana/grafana";
              payload = manifests.passthru.manifests;
              postgresql = machine.config.homelab.postgresql.image.package;
            };
            # The alert rules' PromQL through promtool
            checks.promql = self.lib.alerts.check {
              inherit pkgs;
              inherit (machine) config;
            };
            # Every LogQL query of the dashboards and the alert rules through the pinned Loki
            checks.logql = self.lib.logs.queries {
              inherit pkgs;
              inherit (machine) config;
              # The journal stream of shared's k3s tile on the Cluster board, as shared's own logql check has it
              streams = [
                {
                  source = "journal";
                  node = "nas";
                  unit = "k3s.service";
                  program = "k3s";
                  service_name = "k3s";
                }
              ];
            };
            # The VM tests, under the NixOS test driver (needs KVM): `nix build .#nixosTests.<name>`. They stay out of the
            # checks, so a plain `nix flake check` takes minutes; CI runs both
            legacyPackages.nixosTests = {
              # Grafana with storage's PostgreSQL, and Alloy shipping the pods' and the journal's logs to Loki, on one node
              # on k3s' bundled network
              monitoring = import ./nix/tests/monitoring.nix {
                inherit
                  features
                  shared
                  self
                  inputs
                  pkgs
                  ;
              };
            };
            # That the VM tests evaluate, without building or running them
            checks.nixos-tests = pkgs.writeText "nixos-tests" (
              lib.concatMapStringsSep "\n" (test: builtins.unsafeDiscardOutputDependency test.drvPath) (
                lib.attrValues config.legacyPackages.nixosTests
              )
            );
            packages = {
              options-docs = inputs.docs.lib.docs.options {
                inherit pkgs;
                modules = features;
                repoPath = toString self;
                repoLinkPrefix = "https://github.com/nixos-homelab/monitoring/blob/main";
                prefixGroups = {
                  alloy = [ "homelab.alloy" ];
                  grafana = [ "homelab.grafana" ];
                  kube-state-metrics = [ "homelab.kube-state-metrics" ];
                  node-exporter = [ "homelab.node-exporter" ];
                  loki = [ "homelab.loki" ];
                  mimir = [ "homelab.mimir" ];
                  smartctl-exporter = [ "homelab.smartctl-exporter" ];
                  systemd-exporter = [ "homelab.systemd-exporter" ];
                  zfs-exporter = [ "homelab.zfs-exporter" ];
                  homepage = [ "homelab.homepage.sections" ];
                };
              };
              manual-docs = inputs.docs.lib.mkdocs.manual {
                inherit pkgs;
                rootDoc = ./README.md;
              };
            };
          };
      }
    );
}
