{
  homelab.features.grafana =
    {
      lib,
      config,
      ...
    }:
    {
      # /metrics on the web port, without auth: grafana.ini leaves [metrics] at its defaults
      options.homelab.grafana.metrics.enable = lib.mkOption {
        description = "Whether Alloy scrapes Grafana's own metrics.";
        type = lib.types.bool;
        default = config.homelab.alloy.present;
        defaultText = lib.literalExpression "config.homelab.alloy.present";
      };
      config = lib.mkIf (config.homelab.grafana.enable && config.homelab.grafana.metrics.enable) {
        homelab.alloy.monitors.grafana.port = "web";
      };
    };
}
