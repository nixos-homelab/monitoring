# What modules write into Grafana without running it: their panels on the Home, Workload and overview dashboards, the
# signals their panels share, their alert rules, and whether Grafana runs on the host
{ self, ... }:
{
  homelab.features.grafana-contract =
    { lib, config, ... }:
    let
      cfg = config.homelab.grafana;
      inherit (self.lib) entries;
      annotations =
        dashboard:
        lib.types.attrsOf (
          lib.types.submodule {
            freeformType = lib.types.attrsOf lib.types.anything;
            options.enable = entries.enable "${dashboard} has the annotation";
          }
        );
    in
    {
      options.homelab.grafana = {
        providedBy = lib.mkOption {
          description = "The modules that run Grafana on this host, each adding its name: what `present` is computed from.";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Grafana runs on this host, read-only: true where the Grafana module is on.";
          type = lib.types.bool;
          readOnly = true;
          default = cfg.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.grafana.providedBy != [ ]";
        };
        signals = lib.mkOption {
          description = ''
            Metrics one module provides and other modules' panels use, by what they mean rather than where they come
            from: a function from a PromQL label selector (`node="$node"`, or "") to the query, null while no module
            provides it. A panel that combines with one checks it isn't null, so it doesn't need to know which module or
            exporter is behind it.
          '';
          type = lib.types.submodule {
            options = {
              diskInfo = lib.mkOption {
                description = "One series of value 1 per disk, with its `device` and `model_name` labels.";
                type = lib.types.nullOr (lib.types.functionTo lib.types.str);
                default = null;
              };
              allocatable = lib.mkOption {
                description = "What the nodes can allocate to pods, of a resource (`cpu` in cores, `memory` in bytes), as one series; the selector is the resource.";
                type = lib.types.nullOr (lib.types.functionTo lib.types.str);
                default = null;
              };
              requests = lib.mkOption {
                description = "What the containers matching the selector request of a resource together: `sel: resource: ...`.";
                type = lib.types.nullOr (lib.types.functionTo (lib.types.functionTo lib.types.str));
                default = null;
              };
              limits = lib.mkOption {
                description = "The containers' limits of a resource together, as `requests`.";
                type = lib.types.nullOr (lib.types.functionTo (lib.types.functionTo lib.types.str));
                default = null;
              };
            };
          };
          default = { };
        };
        home = {
          variables = lib.mkOption {
            description = ''
              Variables the panels use, by name, from `lib.grafana.debugSwitch` and the like: modules whose panels filter on
              the same variable define it alike.
            '';
            type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
            default = { };
          };
          health = lib.mkOption {
            description = ''
              The kinds of things whose health the Home dashboard shows, a row each: how many are healthy of all of them,
              over time and right now. `good` and `all` are PromQL giving one series each (`count(zfs_pool_health == 0)`,
              `count(zfs_pool_health)`).
            '';
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    enable = entries.enable "the Home dashboard has the row";
                    title = lib.mkOption {
                      description = "The row's name.";
                      type = lib.types.str;
                      default = name;
                    };
                    description = lib.mkOption {
                      description = "What healthy means for it, for the panel's description.";
                      type = lib.types.str;
                    };
                    good = lib.mkOption {
                      description = "How many are healthy, as one series.";
                      type = lib.types.str;
                    };
                    all = lib.mkOption {
                      description = "How many there are, as one series.";
                      type = lib.types.str;
                    };
                    crit = lib.mkOption {
                      description = "The healthy share below which the row turns red; below 100 % it is orange.";
                      type = lib.types.numbers.between 0 1;
                      default = 0.9;
                    };
                    order = lib.mkOption {
                      description = "Where the row goes, lower first.";
                      type = lib.types.int;
                      default = 500;
                    };
                  };
                }
              )
            );
            default = { };
          };
          areas = lib.mkOption {
            description = ''
              The parts of the homelab that the graphs of CPU, memory and traffic split the containers into, by the
              namespaces each module adds to its area (a repository's modules share one: media, personal, ...). A namespace
              in no area counts as `other`.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  namespaces = lib.mkOption {
                    description = "The namespaces of the area's workloads.";
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                  };
                  color = lib.mkOption {
                    description = "Its colour in the graphs; null picks one from a palette by the area's name.";
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                  };
                };
              }
            );
            default = { };
          };
          annotations = lib.mkOption {
            description = "Moments the Home dashboard's time series mark, from `lib.grafana.annotation`, by name.";
            type = annotations "the Home dashboard";
            default = { };
          };
          graphs = lib.mkOption {
            description = ''
              The panels below the health, packed onto the grid by `order` (each in the highest free spot, then widened into free
              columns to its right), each shown while it has enabled series. Several modules
              can feed one graph: one defines it (title, unit, ...), and each adds its `series`. A series' legend is its name
              unless its query says otherwise.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  title = lib.mkOption {
                    description = "The panel's title.";
                    type = lib.types.str;
                  };
                  description = lib.mkOption {
                    description = "What the panel shows and how it's computed.";
                    type = lib.types.str;
                  };
                  type = lib.mkOption {
                    description = "The panel plugin: timeseries, bargauge, piechart, ...";
                    type = lib.types.str;
                    default = "timeseries";
                  };
                  unit = lib.mkOption {
                    description = "The values' unit.";
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                  };
                  min = lib.mkOption {
                    description = "The axis' or gauge's minimum.";
                    type = lib.types.nullOr lib.types.number;
                    default = null;
                  };
                  max = lib.mkOption {
                    description = "The axis' or gauge's maximum.";
                    type = lib.types.nullOr lib.types.number;
                    default = null;
                  };
                  decimals = lib.mkOption {
                    description = "Decimals shown.";
                    type = lib.types.nullOr lib.types.int;
                    default = null;
                  };
                  thresholds = lib.mkOption {
                    description = "Threshold steps, as `lib.grafana.panel` takes them; null is neutral.";
                    type = lib.types.nullOr (lib.types.listOf (lib.types.attrsOf lib.types.anything));
                    default = null;
                  };
                  stack = lib.mkOption {
                    description = "Whether a time series stacks its series, to show what a total is made of.";
                    type = lib.types.bool;
                    default = false;
                  };
                  legend = lib.mkOption {
                    description = "Its legend: an attrset of `lib.grafana.legends`, or its name.";
                    type = lib.types.nullOr (lib.types.either lib.types.str (lib.types.attrsOf lib.types.anything));
                    default = null;
                  };
                  custom = lib.mkOption {
                    description = "The plugin's fieldConfig.defaults.custom, over the graph's own.";
                    type = lib.types.attrsOf lib.types.anything;
                    default = { };
                  };
                  options = lib.mkOption {
                    description = "The plugin's options.";
                    type = lib.types.attrsOf lib.types.anything;
                    default = { };
                  };
                  overrides = lib.mkOption {
                    description = "Field overrides besides the series' own.";
                    type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
                    default = [ ];
                  };
                  queryOptions = lib.mkOption {
                    description = "QueryOptionsSpec: maxDataPoints, interval, ...";
                    type = lib.types.attrsOf lib.types.anything;
                    default = { };
                  };
                  links = lib.mkOption {
                    description = "Links in the panel's header, to the dashboard with more: [ { title; url; } ].";
                    type = lib.types.listOf (lib.types.attrsOf lib.types.str);
                    default = [ ];
                  };
                  w = lib.mkOption {
                    description = "Its width in grid columns, of 24.";
                    type = lib.types.ints.between 1 24;
                    default = 8;
                  };
                  h = lib.mkOption {
                    description = "Its height in grid rows, of 30 pixels.";
                    type = lib.types.ints.positive;
                    default = 8;
                  };
                  order = lib.mkOption {
                    description = "Where it goes, lower first.";
                    type = lib.types.int;
                    default = 500;
                  };
                  series = lib.mkOption {
                    description = "The series, by name: its query, and how it looks.";
                    type = lib.types.attrsOf (
                      lib.types.submodule {
                        options = {
                          enable = entries.enable "the graph has the series";
                          query = lib.mkOption {
                            description = "The query, from `lib.grafana.prom` or `lib.grafana.loki`, its legend the series' name.";
                            type = lib.types.attrsOf lib.types.anything;
                          };
                          color = lib.mkOption {
                            description = "Its colour, for a query whose legend is the series' name.";
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                          };
                          below = lib.mkOption {
                            description = "Whether it's drawn below the zero line (sent against received, written against read).";
                            type = lib.types.bool;
                            default = false;
                          };
                          overrides = lib.mkOption {
                            description = "Field overrides of its own.";
                            type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
                            default = [ ];
                          };
                          order = lib.mkOption {
                            description = "Where it goes among the graph's series (stacking, legend), lower first.";
                            type = lib.types.int;
                            default = 500;
                          };
                        };
                      }
                    );
                    default = { };
                  };
                };
              }
            );
            default = { };
          };
        };
        overviews = lib.mkOption {
          description = ''
            Overview dashboards from the modules' panels, each provisioned while it has enabled panels. Its name is the
            dashboard's uid; every one links to the others (tag `homelab`).
          '';
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                title = lib.mkOption {
                  description = "The dashboard's title.";
                  type = lib.types.str;
                };
                description = lib.mkOption {
                  description = "What the dashboard shows.";
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                };
                variables = lib.mkOption {
                  description = ''
                    Variables the panels use, from `lib.grafana.queryVariable`, by name: modules adding panels that filter on the
                    same variable define it alike.
                  '';
                  type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
                  default = { };
                };
                annotations = lib.mkOption {
                  description = ''
                    Moments the board's time series mark, from `lib.grafana.annotation`, by name: a reboot, a pool going
                    degraded, a deploy.
                  '';
                  type = annotations "the dashboard";
                  default = { };
                };
                panels = lib.mkOption {
                  description = ''
                    The panels. Those with an `order` under 100 are tiles: they fill strips of up to eight at the top, the
                    tiles of a strip sharing its width, so `w` doesn't matter for them. The rest are packed onto Grafana's
                    24-column grid below, in `order` (lower first, then by name), each where it sits highest. Modules keep
                    their panels together by their orders: 100 to 199 for the first module, and so on.
                  '';
                  type = lib.types.attrsOf (
                    lib.types.submodule {
                      options = {
                        enable = entries.enable "the dashboard has the panel";
                        panel = lib.mkOption {
                          description = "The panel, from `lib.grafana`.";
                          type = lib.types.attrsOf lib.types.anything;
                        };
                        w = lib.mkOption {
                          description = "Its width in grid columns, of 24.";
                          type = lib.types.ints.between 1 24;
                          default = 8;
                        };
                        h = lib.mkOption {
                          description = "Its height in grid rows, of 30 pixels.";
                          type = lib.types.ints.positive;
                          default = 8;
                        };
                        order = lib.mkOption {
                          description = "Where it goes, lower first.";
                          type = lib.types.int;
                          default = 500;
                        };
                      };
                    }
                  );
                  default = { };
                };
              };
            }
          );
          default = { };
        };
        drilldown = {
          rows = lib.mkOption {
            description = ''
              The rows of the Workload dashboard, from the modules' grafana.nix. A row with a `workload` shows only while that
              workload is picked; one without shows for every workload. Queries filter on `namespace="$workload"`.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  enable = entries.enable "the Workload dashboard has the row";
                  row = lib.mkOption {
                    description = "The row, from `lib.grafana.row`.";
                    type = lib.types.attrsOf lib.types.anything;
                  };
                  workload = lib.mkOption {
                    description = "The namespace of the workload the row is about, or null for a row every workload has.";
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                  };
                  order = lib.mkOption {
                    description = "Where the row goes: lower first, rows for every workload at 100 to 199 by convention.";
                    type = lib.types.int;
                    default = 500;
                  };
                };
              }
            );
            default = { };
          };
          variables = lib.mkOption {
            description = ''
              Variables of the Workload dashboard besides `workload`, by name, which its rows filter on: from
              `lib.grafana.levelVariable` and the like. Modules whose rows filter on the same variable define it alike.
            '';
            type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
            default = { };
          };
        };
        alerting = {
          enable = lib.mkEnableOption "Grafana alerting provisioned from Nix" // {
            default = cfg.present;
            defaultText = lib.literalExpression "config.homelab.grafana.present";
          };
          groups = lib.mkOption {
            description = ''
              Alert rules by group, evaluated together every `interval`. A module adds its own in an `alerts.nix` next to
              it, one group named after the module; `lib.grafana.alert` builds a rule. A rule's uid is
              `hl-<group>-<name>`, at most 40 characters. A rule that drops out of here is deleted from Grafana at its next
              start; rules made in Grafana's UI stay.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  enable = entries.enable "Grafana has the group's rules";
                  interval = lib.mkOption {
                    description = "How often the group's rules are evaluated.";
                    type = lib.types.str;
                    default = "1m";
                  };
                  rules = lib.mkOption {
                    description = "The group's rules, as `lib.grafana.alert` builds them (Grafana's provisioning format).";
                    type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
                    default = { };
                  };
                };
              }
            );
            default = { };
          };
        };
      };
      # Defined here for the exporters that read temperatures (sensors in the node exporter, disks in the smartctl
      # exporter), which add only series to it
      config.homelab.grafana.home.graphs.temperatures = {
        title = "Temperatures";
        description = "The hottest hwmon sensor of the host, and the coolest-to-hottest band of the awake disks' SMART temperature; disks last longest below 45 °C";
        unit = "celsius";
        custom = {
          fillOpacity = 0;
          axisSoftMin = 25;
        };
        order = 203;
        w = 6;
        h = 9;
        links = [
          {
            title = "NAS health";
            url = "/d/nas/nas?\${__url_time_range}";
          }
        ];
      };
    };
}
