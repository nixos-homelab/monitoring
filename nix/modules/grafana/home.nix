# The Home dashboard: how the homelab is doing and where its resources go, from the modules' grafana.nix. On top,
# the health of each kind of thing over time (pools, disks, workloads, ...) and its count right now; below, graphs
# that several modules feed: CPU, memory and traffic by area, temperatures, storage, logs. Each panel links to the
# dashboard with more. Grafana opens on it unless homelab.grafana.homeDashboard says otherwise
{ self, ... }:
{
  homelab.features.grafana =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.homelab.grafana.home;
      g = self.lib.grafana;
      byOrder =
        attrs:
        lib.sort (a: b: if a.order == b.order then a.name < b.name else a.order < b.order) (
          lib.mapAttrsToList (name: v: v // { inherit name; }) attrs
        );
      inherit (self.lib) entries;
      health = byOrder (entries.enabled cfg.health);
      graphs = byOrder (
        lib.filterAttrs (_: gr: gr.series != { }) (
          lib.mapAttrs (_: gr: gr // { series = entries.enabled gr.series; }) cfg.graphs
        )
      );
      alerting = config.homelab.grafana.alerting.enable;
      shown = health != [ ] || graphs != [ ] || alerting;

      # What is firing now, from the rules of homelab.grafana.alerting and any made in the UI: a column on the right, beside
      # the health and the first row of graphs
      alertPanels = lib.optional alerting {
        w = 6;
        h = 16;
        panel = g.alertlist {
          title = "Firing";
          description = "Alerts firing or about to (pending), and rules that fail to evaluate; a row opens the rule";
          links = lib.optional config.homelab.mimir.present {
            title = "Alerts";
            url = "/d/alerts/alerts?\${__url_time_range}";
          };
          options = {
            viewMode = "list";
            groupMode = "default";
            showInstances = true;
            maxItems = 20;
            # By importance: firing, then pending, then the rest
            sortOrder = 3;
            stateFilter = {
              firing = true;
              pending = true;
              error = true;
              noData = false;
              normal = false;
              recovering = false;
            };
          };
        };
      };

      # Every row green at 100 %, orange below it, red below its `crit`, as overrides of its series by title
      healthOverrides = map (
        h:
        {
          matcher = {
            id = "byName";
            options = h.title;
          };
          properties = [
            {
              id = "thresholds";
              value = {
                mode = "absolute";
                steps = healthSteps h;
              };
            }
          ];
        }
      ) health;
      healthSteps = h: [
        {
          value = null;
          color = "red";
        }
        {
          value = h.crit;
          color = "orange";
        }
        {
          value = 1;
          color = "green";
        }
      ];
      healthPanels = lib.optionals (health != [ ]) [
        {
          w = if alerting then 14 else 20;
          h = 7;
          panel = g.statusHistory {
            title = "Subsystem health";
            description = "Healthy/total per subsystem, over time: green at 100 %, orange below, red below the subsystem's critical share. ${
              lib.concatMapStringsSep "; " (h: "${h.title}: ${h.description}") health
            }";
            unit = "percentunit";
            decimals = 1;
            thresholds = healthSteps { crit = 0.9; };
            overrides = healthOverrides;
            queryOptions.maxDataPoints = 90;
            links = [
              {
                title = "Cluster";
                url = "/d/cluster/cluster?\${__url_time_range}";
              }
            ];
            queries = map (h: g.prom "((${h.good}) or vector(0)) / (${h.all})" { legend = h.title; }) health;
          };
        }
        {
          w = 4;
          h = 7;
          panel = g.stat {
            title = "Healthy / total";
            description = "The count of each subsystem right now, as Subsystem health counts it";
            unit = "percentunit";
            thresholds = healthSteps { crit = 0.9; };
            overrides = healthOverrides;
            options = {
              textMode = "name";
              graphMode = "none";
              orientation = "horizontal";
              text.valueSize = 14;
            };
            queries = map (
              h:
              g.prom (g.ratioExpr h.good h.all) {
                legend = "${h.title}  {{good}}/{{all}}";
                instant = true;
              }
            ) health;
          };
        }
      ];

      # What Grafana calls a series: its legend where the query sets a fixed one, its name otherwise
      displayName =
        s:
        let
          legend = s.query.spec.query.spec.legendFormat or null;
        in
        if legend != null && !lib.hasInfix "{{" legend then legend else s.name;
      # A series' colour, its place below the zero line, and its own overrides, as overrides of its legend
      seriesOverrides =
        s:
        lib.optional (s.color != null) {
          matcher = {
            id = "byName";
            options = displayName s;
          };
          properties = [
            {
              id = "color";
              value = {
                mode = "fixed";
                fixedColor = s.color;
              };
            }
          ];
        }
        ++ lib.optional s.below {
          matcher = {
            id = "byName";
            options = displayName s;
          };
          properties = [
            {
              id = "custom.transform";
              value = "negative-Y";
            }
          ];
        }
        ++ s.overrides;
      graphPanel =
        gr:
        let
          series = byOrder gr.series;
        in
        {
          inherit (gr) w h;
          panel = g.panel gr.type (
            {
              inherit (gr)
                title
                description
                unit
                min
                max
                decimals
                legend
                options
                queryOptions
                ;
              custom = lib.recursiveUpdate (lib.optionalAttrs (gr.type == "timeseries") {
                stacking.mode = if gr.stack then "normal" else "none";
                fillOpacity = if gr.stack then 70 else 20;
                gradientMode = if gr.stack then "none" else "opacity";
                lineInterpolation = "smooth";
              }) gr.custom;
              # Modules feeding one graph may each give its link
              links = lib.unique gr.links;
              overrides = lib.concatMap seriesOverrides series ++ gr.overrides;
              queries = map (
                s:
                if s.query.spec.query.spec ? legendFormat then
                  s.query
                else
                  lib.recursiveUpdate s.query { spec.query.spec.legendFormat = s.name; }
              ) series;
            }
            // lib.optionalAttrs (gr.thresholds != null) { inherit (gr) thresholds; }
          );
        };
    in
    {
      options.homelab.grafana.home = {
        tiles = lib.mkOption {
          description = ''
            Deprecated and ignored: the single-value tiles of the old Home dashboard. Modules move to `health` and `graphs`;
            the option goes once none sets it.
          '';
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
      };
      config = lib.mkIf config.homelab.grafana.enable {
        homelab.grafana.homeDashboard = lib.mkIf shown (lib.mkDefault "home");
        homelab.grafana.dashboards = lib.mkIf shown {
          home.dashboard = g.dashboard {
            name = "home";
            title = "Home";
            description = "How the homelab is doing and where its resources go; a panel opens its dashboard";
            tags = [ "homelab" ];
            variables = lib.attrValues cfg.variables;
            annotations = map (a: removeAttrs a [ "enable" ]) (
              lib.attrValues (entries.enabled cfg.annotations)
            );
            links = [
              (g.link {
                title = "Dashboards";
                tags = [ "homelab" ];
              })
            ];
            # The graphs' orders close both layouts up: CPU and memory beside the Firing column, network, temperatures and
            # the pools over disk throughput below, then the logs with the library over WAN on the right. Without the
            # column, temperatures takes its place and the library and WAN move up, and the complaints widen to the edge
            layout = g.packFill (healthPanels ++ alertPanels ++ map graphPanel graphs);
          };
        };
      };
    };
}
