# The systemd exporter's alert rule: a host unit failed
{ self, ... }:
{
  homelab.features.systemd-exporter =
    {
      lib,
      config,
      ...
    }:
    let
      g = self.lib.grafana;
      cfg = config.homelab.systemd-exporter;
    in
    {
      config = lib.mkIf (cfg.enable && config.homelab.alloy.present) {
        homelab.grafana.alerting.groups.systemd.rules.unit-failed = g.alert {
          title = "systemd unit failed";
          query = ''max by (node, name) (systemd_unit_state{state="failed"})'';
          above = 0;
          for = "5m";
          severity = "warning";
          summary = "{{ $labels.name }} on {{ $labels.node }} has failed";
          description = "journalctl -u {{ $labels.name }} on the host, or the unit's logs in Grafana";
          dashboardUid = "nas";
        };
      };
    };
}
