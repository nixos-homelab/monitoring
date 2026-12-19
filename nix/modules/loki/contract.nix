# What modules read of Loki without running it: whether it runs on the host, and whether Grafana shows its logs
{ config, ... }:
let
  inherit (config.homelab.features) alloy-contract;
in
{
  homelab.features.loki-contract =
    { lib, config, ... }:
    {
      imports = [ alloy-contract ];
      options.homelab.loki = {
        providedBy = lib.mkOption {
          description = "The modules that run Loki on this host, each adding its name: what `present` is computed from.";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Loki runs on this host, read-only: true where the Loki module is on.";
          type = lib.types.bool;
          readOnly = true;
          default = config.homelab.loki.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.loki.providedBy != [ ]";
        };
        grafana.enable = lib.mkOption {
          description = "Whether Grafana's boards show the logs in Loki: a Workload row, the journal on NAS health, every namespace on Cluster and a Home tile.";
          type = lib.types.bool;
          default =
            config.homelab.loki.present && config.homelab.alloy.present && config.homelab.alloy.logs.enable;
          defaultText = lib.literalExpression "config.homelab.loki.present && config.homelab.alloy.present && config.homelab.alloy.logs.enable";
        };
      };
    };
}
