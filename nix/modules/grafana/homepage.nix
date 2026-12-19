{
  homelab.features.grafana =
    {
      lib,
      config,
      ...
    }:
    {
      config = lib.mkIf config.homelab.grafana.enable {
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
            egress = [ "grafana" ];
          };
        };
      };
    };
}
