{ config, inputs, ... }:
let
  inherit (config.homelab.features) alloy-contract mimir-contract;
in
{
  homelab.features.mimir =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      images = inputs.homelab-shared.lib.images.pinned pkgs ./Dockerfile;
      cfg = config.homelab.mimir;
    in
    {
      imports = [
        inputs.homelab-shared.nixosModules.cluster
        alloy-contract
        mimir-contract
      ];
      options.homelab.mimir = {
        enable = lib.mkEnableOption "Mimir" // {
          default = true;
        };
        retention = lib.mkOption {
          description = "How long metrics should be kept";
          type = lib.types.str;
          default = "1y";
          example = "30d";
        };
      };
      config = lib.mkIf cfg.enable {
        homelab.cluster.images = builtins.attrValues images;
        homelab.mimir.providedBy = [ "mimir" ];
        homelab.kubernetes.submodules.instances.mimir = {
          submodule = "workload";
          args = {
            ingressPort = 8080;
            dataPath = "/data";
            ports.web = {
              containerPort = 8080;
              # The API server's service proxy, for the query API (GET only to the group viewers)
              from = [
                "pods"
                "apiserver"
              ];
            };
            container = {
              image = images."grafana/mimir".ref;
              imagePullPolicy = "Never";
              args = [ "-config.file=/etc/mimir/mimir.yaml" ];
              # With no series limit, memory is what bounds a runaway label: Mimir is killed and restarted, in place of
              # whatever the kernel would pick on a node out of memory
              resources.limits.memory = lib.mkDefault "4G";
              volumeMounts."/etc/mimir" = {
                name = "config";
                readOnly = true;
              };
              startupProbe = {
                httpGet.path = "/ready";
                httpGet.port = "web";
                failureThreshold = 120;
              };
              livenessProbe = {
                httpGet.path = "/ready";
                httpGet.port = "web";
              };
              readinessProbe = {
                httpGet.path = "/ready";
                httpGet.port = "web";
              };
            };
          };
          config.kubernetes.resources = {
            configMaps.mimir.data."mimir.yaml" = builtins.toJSON {
              multitenancy_enabled = false;
              target = lib.concatStringsSep "," [
                "distributor"
                "ingester"
                "querier"
                "query-frontend"
                "query-scheduler"
                "store-gateway"
                "compactor"
              ];
              usage_stats.enabled = false;
              activity_tracker.filepath = "/data/metrics-activity.log";
              limits = {
                compactor_blocks_retention_period = cfg.retention;
                # The limit shields tenants from each other, and there is one. With the default of 150000, the second
                # generation of pod series a rollout puts in memory gets every new series rejected for hours
                max_global_series_per_user = 0;
                # Sharding splits each query 16 ways for queriers to share; on one node it only multiplies the requests,
                # and a dashboard's 40-odd queries at once ran into the scheduler's queue below
                query_sharding_total_shards = 0;
              };
              # A dashboard opened on a tall screen asks for every panel at once: 100 queued per tenant answered the rest
              # with 429
              query_scheduler.max_outstanding_requests_per_tenant = 1000;
              distributor = {
                ring.kvstore.store = "inmemory";
                pool.health_check_ingesters = true;
              };
              ingester.ring = {
                min_ready_duration = "0s";
                final_sleep = "0s";
                num_tokens = 512;
                kvstore.store = "inmemory";
                replication_factor = 1;
              };
              blocks_storage = {
                tsdb.dir = "/data/tsdb";
                bucket_store.sync_dir = "/data/tsdb-sync";
                filesystem.dir = "/data/blocks";
              };
              compactor.data_dir = "/data/compactor";
              ruler.rule_path = "/data/data-ruler";
              ruler_storage = {
                backend = "local";
                local.directory = "/data/rules";
              };
            };
            deployments.mimir.spec.template.spec.volumes.config.configMap.name = "mimir";
          };
        };
      };
    };
}
