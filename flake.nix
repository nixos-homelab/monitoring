{
  description = "NixOS Homelab Monitoring Workloads";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    import-tree.url = "github:denful/import-tree";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.docs.follows = "docs";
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
      inputs.docs.follows = "docs";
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
        dashboards = import ./nix/lib/dashboards { inherit self inputs lib; };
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
            # Dashboard builders for homelab.grafana.dashboards, and `check`, the dashboards of a configuration against
            # the JSON schemas of the Grafana Foundation SDK
            grafana = import ./nix/lib/grafana.nix { inherit lib; } // {
              inherit (dashboards) check;
            };
            # The PromQL of the alert rules through promtool
            alerts = import ./nix/lib/alerts.nix { inherit self inputs lib; };
            # The workloads of a configuration without the implementations of contracts
            providers = import ./nix/lib/providers.nix { inherit self inputs lib; };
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
            shared = [ inputs.homelab-shared.nixosModules.k3s ];
            # The host files of the README, by feature, and the inputs they import from
            hosts.grafana = ./nix/hosts/grafana.nix;
            hostInputs = inputs // {
              homelab-monitoring = self;
            };
            # Every module of this flake on, with the check dashboard as the home dashboard
            everything = {
              imports = [ inputs.homelab-shared.nixosModules.homepage ];
              homelab = {
                # A board through every builder, as the home dashboard
                grafana.homeDashboard = "check";
                grafana.dashboards.check.dashboard = import ./nix/checks/dashboard.nix {
                  inherit (self.lib) grafana;
                };
                # Rules through the builder for both datasources and a contact point notified of critical alerts;
                # the check drops the last rule and expects the prune to delete it
                grafana.alerting = import ./nix/checks/alerting.nix { inherit (self.lib) grafana; };
                # For lock-images, which locks the sources the manifests check names
                cluster.sourceLocks.${toString ./.github/pins.lock}.${schemas.key} = schemas.unlocked;
              };
            };
            schemas = dashboards.schemas pkgs;
            machine = inputs.nixpkgs.lib.nixosSystem {
              specialArgs.inputs = hostInputs;
              modules =
                shared
                ++ features
                ++ lib.attrValues hosts
                ++ [
                  inputs.homelab-shared.lib.checks.fixture
                  { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                  everything
                ];
            };
            manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              inherit (machine) config;
            };
          in
          {
            # One lock node per homelab repo
            checks.flake-lock = inputs.homelab-shared.lib.checks.flakeLock {
              inherit pkgs;
              lockFile = ./flake.lock;
            };
            # The follows that flake-edit derives from the lock
            checks.flake-follows = inputs.homelab-shared.lib.checks.flakeFollows {
              inherit pkgs;
              flake = ./flake.nix;
              lockFile = ./flake.lock;
            };
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            checks.formatting = pkgs.runCommand "formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
              find ${self} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';
            # Each workload feature evaluates with k3s and the host modules of shared and of the feature, and nothing else
            checks.alone = inputs.homelab-shared.lib.checks.alone {
              inherit pkgs;
              inputs = hostInputs;
              features = lib.getAttrs [
                "alloy"
                "grafana"
                "grafana-mcp"
                "kube-state-metrics"
                "loki"
                "mimir"
                "node-exporter"
                "smartctl-exporter"
                "systemd-exporter"
                "zfs-exporter"
              ] self.nixosModules;
              inherit hosts;
              readme = ./README.md;
            };
            checks.manifests = manifests;
            # The workloads of this flake and its host files without homepage and with Alloy off
            checks.without-providers = self.lib.providers.check {
              inherit pkgs;
              inputs = hostInputs;
              modules = features ++ lib.attrValues hosts ++ [ { homelab.alloy.enable = false; } ];
              providers = [
                "alloy"
                "homepage"
              ];
            };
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
            # The dashboards against the JSON schemas of the Grafana Foundation SDK
            checks.dashboards = self.lib.grafana.check {
              inherit pkgs;
              inherit (machine) config;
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
                  hosts
                  hostInputs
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
