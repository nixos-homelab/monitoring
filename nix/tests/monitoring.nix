# Grafana, Alloy and Loki on one node with k3s' bundled network (no networking modules) and storage's PostgreSQL,
# under the NixOS test driver. What the grafana check can't see: the dashboards as the kubelet mounts them, PostgreSQL
# behind Grafana, the env reaching the pod. What the logs check can't see: Alloy tailing the pods through the API server
# (its RBAC, the node filter), reading the node's journal through the hostPath (the gid, the machine id), and reaching
# Loki past the policies. Mimir and the exporters stay off; Grafana doesn't need them to start
{
  features,
  shared,
  hosts,
  hostInputs,
  self,
  inputs,
  pkgs,
}:
inputs.homelab-shared.lib.vm.suite {
  inherit pkgs;
  cases = [
    {
      name = "alloy";
      files = [ ../modules/alloy/test.py ];
    }
    {
      name = "grafana";
      files = [ ../modules/grafana/test.py ];
    }
  ];
  name = "monitoring";
  node.specialArgs.inputs = hostInputs;
  nodes.node =
    { pkgs, ... }:
    {
      imports =
        shared
        ++ [ inputs.homelab-storage.nixosModules.local-path ]
        ++ features
        ++ builtins.attrValues hosts
        ++ [ inputs.homelab-shared.lib.vm.bundled ];
      homelab = {
        # The volumes of PostgreSQL, Alloy and Loki, directories on the node
        local-path.enable = true;
        workloads.securityContext = {
          runAsUser = 900;
          runAsGroup = 900;
        };
        grafana = {
          # A board through every builder, as the home dashboard
          homeDashboard = "check";
          dashboards.check.dashboard = import ../checks/dashboard.nix { inherit (self.lib) grafana; };
        };
        # Imported with the rest of monitoring, which this test doesn't run
        mimir.enable = false;
        kube-state-metrics.enable = false;
        node-exporter.enable = false;
        smartctl-exporter.enable = false;
        systemd-exporter.enable = false;
        zfs-exporter.enable = false;
      };
      environment.systemPackages = [ pkgs.curl ];
      virtualisation.memorySize = 6144;
    };
}
