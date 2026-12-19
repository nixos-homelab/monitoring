# Grafana, Alloy and Loki on one node with k3s' bundled network (no networking modules) and storage's PostgreSQL,
# under the NixOS test driver. What the grafana check can't see: the dashboards as the kubelet mounts them, PostgreSQL
# behind Grafana, the env reaching the pod. What the logs check can't see: Alloy tailing the pods through the API server
# (its RBAC, the node filter), reading the node's journal through the hostPath (the gid, the machine id), and reaching
# Loki past the policies. Mimir and the exporters stay off; Grafana doesn't need them to start
{
  features,
  shared,
  self,
  inputs,
  pkgs,
}:
pkgs.testers.runNixOSTest {
  name = "monitoring";
  nodes.node =
    { lib, pkgs, ... }:
    {
      imports =
        shared
        ++ lib.attrValues inputs.homelab-storage.nixosModules
        ++ features
        ++ [ inputs.homelab-shared.lib.checks.fixture ];
      networking.hostName = lib.mkForce "node";
      homelab = {
        k3s = {
          bundledNetworking = true;
          dataDir = lib.mkForce "/var/lib/k3s";
        };
        # The volumes of PostgreSQL, Alloy and Loki, directories on the node
        local-path.enable = true;
        # Imported with the rest of storage, which this test doesn't run
        nfs-provisioner.enable = false;
        redis.enable = false;
        smb.enable = false;
        workloads.securityContext = {
          runAsUser = 900;
          runAsGroup = 900;
        };
        postgresql.enable = true;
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
      # The units a real machine has, which store the Secrets as soon as k3s is up, before the pods that need them start
      setup-secrets = {
        enable = true;
        autoSetup = true;
      };
      # On a real machine a filesystem of its own, which exists before k3s starts
      systemd.tmpfiles.rules = [
        "d /var/lib/k3s 0700 root root -"
      ];
      environment.systemPackages = [ pkgs.curl ];
      # k3s waits for a default route; the test network has none
      networking.defaultGateway = {
        address = "192.168.1.254";
        interface = "eth1";
      };
      virtualisation = {
        memorySize = 6144;
        cores = 4;
        diskSize = 8192;
      };
    };
  testScript = builtins.readFile ./monitoring.py;
}
