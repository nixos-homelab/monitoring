{ inputs, self, ... }:
{
  lib,
  config,
  ...
}:
let
  cfg = config.homelab.homepage.integrations.grafana;
in
{
  options.homelab.homepage.integrations.grafana = {
    enable = lib.mkOption {
      description = "integration of grafana with homepage";
      type = lib.types.bool;
      default = config.homelab.grafana.enable && config.homelab.homepage.enable;
    };
  };
  imports = [
    inputs.homelab-shared.nixosModules.homepage
    self.nixosModules.homepage
  ];
  config = lib.mkIf cfg.enable {
    homelab.kubernetes.submodules.instances.homepage.args.allowEgress = [ "grafana" ];
    homelab.homepage = {
      sections.Monitoring.enable = lib.mkDefault true;
      services.Monitoring.Grafana = {
        enable = lib.mkDefault true;
        icon = "grafana.png";
        description = "Grafana";
        href = "https://grafana.${config.homelab.workloads.domain}";
        widgets = [
          {
            type = "grafana";
            url = "http://grafana.grafana:3000";
            version = 2;
            fields = [
              "totalalerts"
              "alertstriggered"
            ];
            headers = {
              X-WEBAUTH-USER = "admin";
              X-WEBAUTH-ROLE = "Admin";
            };
          }
        ];
      };
    };
  };
}
