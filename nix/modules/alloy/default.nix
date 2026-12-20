{
  config,
  inputs,
  self,
  ...
}:
let
  inherit (config.homelab.features)
    alloy-contract
    grafana-contract
    loki-contract
    mimir-contract
    ;
in
{
  homelab.features.alloy =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    let
      images = inputs.homelab-shared.lib.images.pinned pkgs ./Dockerfile;
      cfg = config.homelab.alloy;
      monitors = self.lib.entries.enabled cfg.monitors;
      nodeTargets = self.lib.entries.enabled cfg.nodeTargets;
      workloads = config.homelab.workloads;
      kubelib = inputs.kube-generators.lib { inherit pkgs; };
      prometheusCrds = pkgs.fetchurl {
        url = "https://github.com/prometheus-operator/prometheus-operator/releases/download/v0.86.2/stripped-down-crds.yaml";
        hash = "sha256-fJ1FUzOsXqeDfV8OTt2WZpjkTt15EIuv3YUI8tpQO1s=";
      };
      labels."app.kubernetes.io/name" = "alloy";
      hostname = "alloy.${workloads.domain}";
      # The node role's address is the node's and the kubelet's port, of this node alone (discovery.kubernetes "nodes")
      nodeTargetsConfig = lib.concatStrings (
        lib.mapAttrsToList (
          name: t:
          let
            id = "node_" + lib.replaceStrings [ "-" ] [ "_" ] name;
          in
          ''
            discovery.relabel "${id}" {
              targets = discovery.kubernetes.nodes.targets
              rule {
                source_labels = ["__address__"]
                regex         = "(.+):\\d+"
                target_label  = "__address__"
                replacement   = "$1:${toString t.port}"
              }
              rule {
                source_labels = ["__meta_kubernetes_node_name"]
                target_label  = "instance"
              }
              rule {
                source_labels = ["__meta_kubernetes_node_name"]
                target_label  = "node"
              }
            }
            prometheus.scrape "${id}" {
              targets    = discovery.relabel.${id}.output
              job_name   = "${name}"
              forward_to = [prometheus.remote_write.mimir.receiver]
            }
          ''
        ) nodeTargets
      );
    in
    {
      imports = [
        inputs.homelab-shared.nixosModules.cluster
        alloy-contract
        grafana-contract
        loki-contract
        mimir-contract
      ];
      options.homelab.alloy = {
        enable = lib.mkEnableOption "alloy" // {
          default = true;
        };
        metrics.enable = lib.mkOption {
          description = "Whether Alloy scrapes its own metrics.";
          type = lib.types.bool;
          default = true;
        };
      };
      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          {
            # Its own metrics on the web port. A pod reaching its own address never leaves its network namespace; the egress
            # label is for the Alloy pods of other nodes
            homelab.alloy.monitors.alloy = lib.mkIf cfg.metrics.enable { port = "web"; };
            homelab.alloy.providedBy = [ "alloy" ];
            homelab.cluster.images = builtins.attrValues images;
            homelab.cluster.manifests = {
              prometheus-crds.source = prometheusCrds;
            };
            # ServiceMonitor and the other prometheus-operator kinds, typed from the CRDs installed above
            homelab.kubernetes.kubernetes.customTypes = lib.concatMap inputs.homelab-shared.lib.crd2types.customTypes (
              kubelib.fromYAML (builtins.readFile prometheusCrds)
            );
            homelab.kubernetes.submodules.instances.alloy-dynamic = {
              submodule = "manifest";
              config = {
                kubernetes.namespace = "alloy";
                # In the manifest with the namespace, as `alloy-static` came before it (see cert-manager in homelab-shared)
                kubernetes.api.resources = inputs.homelab-shared.lib.k8s.toResources (
                  kubelib.fromYAML (builtins.readFile ./alloy.yaml)
                );
                kubernetes.resources = {
                  # Cluster-scoped: no namespace, which kubenix gives every object by default
                  namespaces.alloy.metadata.namespace = null;
                  configMaps.alloy = {
                    metadata = { inherit labels; };
                    data."alloy-config.alloy" =
                      builtins.readFile ./alloy-config.alloy
                      + nodeTargetsConfig
                      + lib.optionalString cfg.logs.enable (cfg.logs.sources + cfg.logs.pipeline);
                  };
                  # In Alloy's namespace, each selecting its Services' namespace: they exist only while Alloy does
                  serviceMonitors = lib.mapAttrs (_: m: {
                    metadata = { inherit labels; };
                    spec = {
                      namespaceSelector.matchNames = [ m.namespace ];
                      selector.matchLabels = m.selector;
                      endpoints = [
                        (lib.recursiveUpdate (
                          {
                            inherit (m) port;
                            relabelings = [
                              {
                                sourceLabels = [ "__meta_kubernetes_pod_node_name" ];
                                targetLabel = "node";
                              }
                            ]
                            ++ lib.optional m.perNode {
                              sourceLabels = [ "__meta_kubernetes_pod_node_name" ];
                              targetLabel = "instance";
                            };
                          }
                          // lib.optionalAttrs (m.path != null) { inherit (m) path; }
                        ) m.endpoint)
                      ];
                    };
                  }) monitors;
                  persistentVolumeClaims.alloy.spec = {
                    accessModes = [ "ReadWriteOnce" ];
                    resources.requests.storage = "1Gi";
                    volumeMode = "Filesystem";
                  };
                  # No submodule writes a Gateway next to a DaemonSet: the Gateway and HTTPRoutes of the workload submodule,
                  # written out
                  gateways.alloy = {
                    metadata = {
                      inherit labels;
                      annotations."cert-manager.io/cluster-issuer" = workloads.acmeProvider;
                    };
                    spec = {
                      gatewayClassName = workloads.gatewayClassName;
                      listeners = [
                        {
                          inherit hostname;
                          name = "alloy-cleartext-redirect";
                          port = 80;
                          protocol = "HTTP";
                        }
                        {
                          inherit hostname;
                          name = "alloy";
                          port = 443;
                          protocol = "HTTPS";
                          tls.mode = "Terminate";
                          tls.certificateRefs = [ { name = "alloy-tls"; } ];
                        }
                      ];
                    };
                  };
                  hTTPRoutes = {
                    alloy = {
                      metadata = { inherit labels; };
                      spec = {
                        parentRefs = [
                          {
                            name = "alloy";
                            port = 443;
                          }
                        ];
                        hostnames = [ hostname ];
                        rules = [
                          {
                            matches = [
                              {
                                path.type = "PathPrefix";
                                path.value = "/";
                              }
                            ];
                            backendRefs = [
                              {
                                name = "alloy";
                                port = 3000;
                              }
                            ];
                          }
                        ];
                      };
                    };
                    alloy-cleartext-redirect = {
                      metadata = { inherit labels; };
                      spec = {
                        parentRefs = [
                          {
                            name = "alloy";
                            port = 80;
                          }
                        ];
                        hostnames = [ hostname ];
                        rules = [
                          {
                            filters = [
                              {
                                type = "RequestRedirect";
                                requestRedirect.scheme = "https";
                                requestRedirect.statusCode = 301;
                              }
                            ];
                          }
                        ];
                      };
                    };
                  };
                };
                submodules.instances = {
                  alloy = {
                    submodule = "daemonset";
                    args = {
                      # kubelet: its node's kubelet, port 10250, scraped in alloy-config.alloy
                      allowEgress = [
                        "apiserver"
                        "kubelet"
                      ]
                      ++ lib.optional config.homelab.loki.present "loki"
                      ++ lib.optional config.homelab.mimir.present "mimir"
                      ++ lib.attrNames nodeTargets
                      ++ lib.filter (e: e != null) (lib.mapAttrsToList (_: m: m.egress) monitors);
                      ports.web = {
                        containerPort = 3000;
                        from = [
                          "pods"
                          "gateway"
                        ];
                      };
                      container = {
                        image = images."docker.io/grafana/alloy".ref;
                        imagePullPolicy = "Never";
                        args = [
                          "run"
                          "/etc/alloy/alloy-config.alloy"
                          "--storage.path=/data"
                          "--server.http.listen-addr=0.0.0.0:3000"
                          # Its usage report goes to stats.grafana.org, which it has no egress to: a warning every 4 h
                          "--disable-reporting"
                        ];
                        env.HOSTNAME.valueFrom.fieldRef.fieldPath = "spec.nodeName";
                        readinessProbe = {
                          httpGet = {
                            path = "/-/ready";
                            port = "web";
                            scheme = "HTTP";
                          };
                          initialDelaySeconds = 10;
                          timeoutSeconds = 1;
                        };
                        volumeMounts = {
                          "/etc/alloy".name = "config";
                          "/data".name = "data";
                        }
                        // lib.optionalAttrs cfg.logs.enable {
                          "/var/log/journal" = {
                            name = "journal";
                            readOnly = true;
                          };
                          "/etc/machine-id" = {
                            name = "machine-id";
                            readOnly = true;
                          };
                        };
                      };
                    };
                    config.kubernetes.resources.daemonSets.alloy.spec = {
                      minReadySeconds = 10;
                      template.metadata.annotations."kubectl.kubernetes.io/default-container" = "alloy";
                      template.spec = {
                        # The ServiceAccount of alloy.yaml, which its ClusterRole is bound to
                        serviceAccountName = "alloy";
                        containers.config-reloader = {
                          image = images."quay.io/prometheus-operator/prometheus-config-reloader".ref;
                          imagePullPolicy = "Never";
                          args = [
                            "--watched-dir=/etc/alloy"
                            "--reload-url=http://localhost:3000/-/reload"
                          ];
                          volumeMounts."/etc/alloy".name = "config";
                        };
                        volumes = {
                          config.configMap.name = "alloy";
                          data.persistentVolumeClaim.claimName = "alloy";
                        }
                        // lib.optionalAttrs cfg.logs.enable {
                          journal.hostPath = {
                            path = "/var/log/journal";
                            type = "Directory";
                          };
                          machine-id.hostPath = {
                            path = "/etc/machine-id";
                            type = "File";
                          };
                        };
                        # The journal's files are the systemd-journal group's. In place of the workloads' default, which is
                        # mkDefault
                        securityContext.supplementalGroups = lib.mkIf cfg.logs.enable (
                          workloads.securityContext.supplementalGroups ++ [ config.ids.gids.systemd-journal ]
                        );
                      };
                    };
                  };
                  # A key apart from the DaemonSet instance, the same object name
                  alloy-service = {
                    name = "alloy";
                    submodule = "service";
                    args.ports.web = 3000;
                  };
                };
              };
            };
          }
          {
            # A policy per monitor with a podPort: Alloy reaches that port of the pods and nothing else of the workload. In
            # the target's own instance where it has one, so the policy and its namespace share a manifest
            homelab.kubernetes.submodules.instances = lib.mkMerge (
              lib.mapAttrsToList (
                name: m:
                let
                  policy = {
                    name = "${name}-metrics";
                    submodule = "pods";
                    args = {
                      inherit (m) selector;
                      ports.metrics = m.podPort;
                    };
                  };
                in
                if m.manifest != null then
                  { ${m.manifest}.config.submodules.instances."${name}-metrics" = policy; }
                else
                  {
                    "${name}-metrics-policy" = {
                      submodule = "manifest";
                      config = {
                        kubernetes.namespace = m.namespace;
                        submodules.instances.metrics = policy;
                      };
                    };
                  }
              ) (lib.filterAttrs (_: m: m.podPort != null) monitors)
            );
          }
        ]
      );
    };
}
