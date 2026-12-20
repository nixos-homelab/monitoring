# What modules read of Loki without running it: whether it runs on the host, and whether Grafana queries its logs
{ config, ... }:
let
  inherit (config.homelab.features) alloy-contract;
in
{
  homelab.features.loki-contract =
    { lib, config, ... }:
    let
      cfg = config.homelab.loki;
    in
    {
      imports = [ alloy-contract ];
      options.homelab.loki = {
        providedBy = lib.mkOption {
          description = "Modules that run Loki on this host, each adding its name where it is on";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Loki runs on this host";
          type = lib.types.bool;
          default = cfg.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.loki.providedBy != [ ]";
          readOnly = true;
        };
        grafana.enable = lib.mkOption {
          description = "Whether Grafana queries the logs in Loki: a Workload row, the journal on NAS health, every namespace on Cluster and a Home tile on the boards, and the alert rules on kernel errors, OOM kills and ZED events.";
          type = lib.types.bool;
          default =
            config.homelab.loki.present && config.homelab.alloy.present && config.homelab.alloy.logs.enable;
          defaultText = lib.literalExpression "config.homelab.loki.present && config.homelab.alloy.present && config.homelab.alloy.logs.enable";
        };
      };
    };
}
