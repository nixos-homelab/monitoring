# nixos-homelab-monitoring

Observability stack on top of [nixos-homelab](https://github.com/nixos-homelab/shared):
Grafana, long-term metrics storage, and the exporters/collectors that
feed it, for both cluster and host-level monitoring.

For the full list of module options, see [the documentation](https://nixos-homelab.github.io/monitoring/), under Options.

## Setup

```nix
{
  inputs = {
    ...
    homelab-monitoring = {
      url = "github:nixos-homelab/monitoring";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ...
  };
}
```

A host sets what the [setup of shared](https://github.com/nixos-homelab/shared#setup) names and imports the features
it runs, such as `inputs.homelab-monitoring.nixosModules.mimir`. A host that runs grafana adds the PostgreSQL it stores
data in:

```nix
{ inputs, ... }:
{
  imports = [
    inputs.homelab-monitoring.nixosModules.grafana
    inputs.homelab-storage.nixosModules.postgresql
  ];
}
```

- `homelab-storage.nixosModules.postgresql`: the PostgreSQL that Grafana stores data in.

Importing a module turns its workload on; `homelab.<name>.enable = false` turns it off.

## Modules

- **grafana**: dashboards, provisioned with datasources for Mimir and Loki.
  `homelab.grafana.dashboards.<name>` provisions a dashboard (read-only in
  the UI), and `homelab.grafana.homeDashboard` makes one Grafana's home. The health rows and graphs of the modules
  (`homelab.grafana.home`) make a Home dashboard, which is the home by default.
  `homelab.grafana.alerting` provisions alert rules and where they notify (see Alerting below). It imports
  grafana-mcp.
- **grafana-mcp**: [mcp-grafana](https://github.com/grafana/mcp-grafana) as the MCP server `grafana` of the agents of
  the configuration (`homelab.mcp.servers` of `homelab-development`), with the read tools only, signed in as a Viewer
  through the login headers Grafana trusts. It imports the Grafana contract and not the workload, so a configuration
  whose agents reach a Grafana that runs elsewhere imports it alone.
- **grafana-contract**: the options of Grafana that other modules read and write, without the module that runs it:
  the Home dashboard (`homelab.grafana.home`), `overviews`, the rows and variables of the Workload dashboard
  (`drilldown`), `signals`, the alert groups and `homelab.grafana.alerting.enable`. `homelab.grafana.present` is
  read-only, true where Grafana is on.
- **mimir**: long-term Prometheus-compatible metrics storage.
- **loki**: log storage, one binary on its volume, with `homelab.loki.retention` (30 days by default). On, it has
  Alloy ship the logs (see Logs below).
- **alloy**: the [Grafana Alloy](https://grafana.com/docs/alloy/) agent, a DaemonSet that scrapes the metrics of
  `homelab.alloy.monitors` into Mimir and, with Loki on, ships the logs of the pods and the journal of its node.
- **alloy-contract**, **loki-contract**, **mimir-contract**: the options of Alloy, Loki and Mimir that other modules
  read and write, without the modules that run them. Each has `homelab.<name>.present`, read-only, true where that
  module is on. The Alloy contract also holds the monitors, the node targets, the log sources and the generic log
  formats.
- **kube-state-metrics**: metrics about the cluster's objects (Deployments,
  pods, nodes, ...), Secrets excepted.
- **node-exporter**: host-level metrics (CPU, memory, disk, network).
- **smartctl-exporter**: disk S.M.A.R.T. health metrics, from a NixOS service on each host.
- **systemd-exporter**: the state of each host's systemd units, failed ones included, from a NixOS service on each host.
- **zfs-exporter**: ZFS pool and dataset metrics, from a NixOS service on each host.
- **homepage**: the layout of the Monitoring section of homepage (`homelab.homepage.sections.Monitoring`), against the
  homepage contract of `homelab-shared`.

kube-state-metrics, node-exporter and the three host exporters run where Alloy is present: a host imports the modules of
the providers it runs. smartctl-, systemd- and zfs-exporter import the contracts of Alloy and Grafana only and deploy
nothing without Alloy. kube-state-metrics and node-exporter import `cluster` of shared as well.

`lib.providers.check` evaluates the modules of a repo with the contracts of Alloy, Grafana, homepage, Loki and Mimir
and none of their implementations (`providers` names others). It fails where one of them is present, where a host
exporter is set up for Alloy, or where anything Alloy would scrape is deployed, the cert-manager release aside:

```nix
checks.without-providers = inputs.homelab-monitoring.lib.providers.check {
  inherit pkgs;
  modules = features;
};
```

## Logs

Alloy tails the containers of the pods on its node through the API server and the journal of the node through a
read-only hostPath, and writes one Loki record per log record:

- the line is the message alone; a stack trace, a goroutine dump or a PostgreSQL ERROR with its DETAIL is one record;
- labels: `source` (`pod` or `journal`), `node`, `namespace` and `container` (pods) or `unit` (journal),
  `service_name` (the application: the `app.kubernetes.io/name` of the pod, the unit), `program` (what wrote the line: the
  container, a process a format picks out, the `SYSLOG_IDENTIFIER` in the journal) and `level`;
- `level` is one of the names of `homelab.alloy.logs.levels` (error, warning, info, verbose, debug) or `unknown`,
  mapped from whatever the program writes (`#` from Redis, `30` from pino, `W` from klog, the priority in the journal);
- fields under the names of `homelab.alloy.logs.fields` (`component`, `caller`, `error`, `request_id`, ...) as
  structured metadata, with the pod and, where the message is something else, the original line as `raw`.

A module says how its containers write: `homelab.alloy.logs.pods.<name>` names a format of
`homelab.alloy.logs.formats` (logfmt, json, klog, go, golog, nest and plain from this repo, or a dialect the module adds) and
gives example lines with the records they must become; `homelab.alloy.logs.journal.<program>` does the same for the
journal. Containers no module describes get a format by the look of each line. `lib.logs.check` runs the pipeline on
the examples with the pinned Alloy and Loki in a build. The machine has shared k3s and fixture and Alloy and Loki of
this repo; the caller passes the features it needs, which run where they are imported, with `features` its own
`lib.attrValues config.homelab.features`:

```nix
checks.logs = inputs.homelab-monitoring.lib.logs.check {
  inherit pkgs;
  modules = features;
};
```

The host files of a repo go into `modules` too, with `inputs` for them to import from, the flake inputs of the repo
and the repo under its own input name. `lib.alerts.check` and `lib.providers.check` take the same arguments:

```nix
checks.logs = inputs.homelab-monitoring.lib.logs.check {
  inherit pkgs;
  inputs = inputs // { homelab-media = self; };
  modules = features ++ [ ./nix/hosts/plex.nix ];
};
```

## Dashboards

`lib.grafana` builds dashboards in Grafana's v2 resource format, with the
Mimir datasource set on every query. Panels go where they are shown, in
the layout; `dashboard` numbers them.

```nix
{ inputs, ... }:
{
  homelab.grafana.dashboards.nas.dashboard =
    with inputs.homelab-monitoring.lib.grafana;
    dashboard {
      name = "nas";
      title = "NAS";
      layout = rows [
        (row { title = "CPU"; } (autoGrid { } [
          (timeseries {
            title = "Busy";
            unit = "percentunit";
            queries = [
              (prom ''1 - avg(rate(node_cpu_seconds_total{mode="idle"}[$__rate_interval]))'' { })
            ];
          })
        ]))
      ];
    };
}
```

Builders: `dashboard`; layouts `grid`, `autoGrid`, `rows`/`row`,
`tabs`/`tab`; panels `timeseries`, `stat`, `gauge`, `bargauge`, `table`,
`stateTimeline`, `text`, or `panel "<plugin>"` for any other; `prom` for a
query, `queryVariable`, `link`, and `whenVariable` to show a row, tab or
item only for a variable's value. `at order w h panel` places a panel on an
overview (`homelab.grafana.overviews.<name>.panels`), and `rightAxis` puts a
second series of a time series on the right axis, dashed:
`overrides = [ (rightAxis "queued jobs" { unit = "short"; }) ];`. A dashboard can also be a JSON file
(`dashboards.<name>.dashboard = ./board.json;`).

`lib.grafana.check`, called as `lib.logs.check` is, validates every dashboard of `homelab.grafana.dashboards` against
the JSON schemas of the [Grafana Foundation SDK](https://github.com/grafana/grafana-foundation-sdk): the resource, the
options and custom field config of each panel and each query. It fails on a misspelt or unknown field, which Grafana
accepts and ignores. The schemas move with releases of the SDK, pinned in `.github/workflows/pins.yaml`, not with
Grafana. A dashboard in a format other than v2 fails, and the options of `alertlist` panels go unchecked, as the SDK has
no schema for them.

```nix
checks.dashboards = inputs.homelab-monitoring.lib.grafana.check {
  inherit pkgs;
  inputs = inputs // { homelab-media = self; };
  modules = features ++ [ ./nix/hosts/plex.nix ];
};
```

### Screenshots

`lib.screenshots` renders dashboards without a cluster: the pinned Grafana
on a dashboard's JSON, its Mimir datasource pointed at a Prometheus that
serves samples generated for the dashboard's queries, and headless Chromium
taking the whole page as a PNG. Each dashboard is a derivation of its own,
so a changed one renders again on its own, in seconds.

```console
$ nix build .#screenshots.nas           # the mixed scenario
$ nix build .#screenshots.nas.failing   # or healthy
$ nix build .#screenshots.all           # every dashboard, mixed
```

Next to `<name>.png`, `<name>.log` lists every query the page ran, with
what came back (frames and rows, no data, or the error), and what the page
reported.

The data comes from a scenario (`lib.screenshots.scenarios`: `healthy`,
`mixed`, `failing`): label tables that keep a workload's namespace, pod and
job together across the metrics a query joins, and per-metric specs where a
metric's name says too little. `scenarios.nix` documents the format; a repo
with metrics of its own extends one with `lib.recursiveUpdate`. A machine's
own dashboards:

```nix
legacyPackages.screenshots = inputs.homelab-monitoring.lib.screenshots.forDashboards {
  inherit pkgs;
  inherit (self.nixosConfigurations.nas.config.homelab.grafana) dashboards;
  # A render with the dashboard's variables set
  variants.workload-sonarr = {
    dashboard = "workload";
    variables.workload = "sonarr";
  };
};
```

## Alerting

Alert rules come with the modules they watch, as dashboards do: a module adds a group named after it to
`homelab.grafana.alerting.groups`, built with `lib.grafana.alert`. A rule is an instant query against Mimir (or Loki
with `datasource = "loki"`), its last value per series held against a threshold for a while. Thresholds live in rules,
not on panels.

```nix
{ inputs, ... }:
{
  homelab.grafana.alerting.groups.zfs.rules.pool-degraded = inputs.homelab-monitoring.lib.grafana.alert {
    title = "Pool not online";
    query = ''max by (zpool) (node_zfs_zpool_state{state!="online"})'';
    above = 0;
    for = "1m";
    severity = "critical";
    summary = "Pool {{ $labels.zpool }} is not online";
  };
}
```

This flake's modules bring their own, each a group named after the module, on with the module where Alloy runs;
`homelab.grafana.alerting.groups.<group>.enable = false` turns one off:

| Module | Critical | Warning |
| --- | --- | --- |
| zfs-exporter | pool not ONLINE, over 90 %, ZED data errors | over 80 %, full within a week, ZED checksum or I/O errors, a vdev leaving ONLINE, no metrics |
| smartctl-exporter | SMART failed | a disk over 55 °C for 15 minutes, no metrics |
| systemd-exporter | | a unit failed for 5 minutes |
| kube-state-metrics | a node NotReady | a container stuck waiting or restarting, a workload short of replicas, a failed Job |
| alloy | | a scrape target down, kernel I/O errors and OOM kills in the journal |

The ZED rules read ZED's journal lines (`all-syslog.sh`, tagged `zed`) through Loki, so they need ZED logging to
syslog on the host.

`severity` routes an alert: `critical` and `warning` notify the contact point `homelab.grafana.alerting.notify`
names for them, `info` only shows in the Firing list on Home. Contact points are Grafana integrations of any type;
their secrets come from Secrets in Grafana's namespace (`environmentSecrets`), named in the settings as `$NAME`:

```nix
homelab.grafana.alerting = {
  contactPoints.phone = [
    {
      type = "webhook";
      settings.url = "$NOTIFY_URL";
    }
  ];
  environmentSecrets = [ "notify" ];
  notify.critical = "phone";
  notify.warning = "phone";
};
```

Grafana starts without those Secrets. Until a variable is set, the init container leaves out the integrations that
name it, and the routes to a contact point left without integrations, so those alerts go nowhere. Grafana reads the
variables only when it starts: the setup-secrets destination writing a Secret restarts it with
`restart = [ "deployment/grafana" ]`.

Grafana's default notification lists every label, query value and link. The module provisions shorter texts,
`homelab.grafana.alerting.messages`: `title` (the alert's name, how many fire, whether they resolved) and `message`
(each alert's summary and description, in HTML), for the settings of an integration that takes them:

```nix
contactPoints.phone = [
  {
    type = "pushover";
    settings = {
      userKey = "$PUSHOVER_USER_KEY";
      apiToken = "$PUSHOVER_TOKEN";
    } // config.homelab.grafana.alerting.messages;
  }
];
```

With Mimir enabled, the Alerts dashboard shows what fires now and what fired over its time range: counts by
severity, pending alerts, failing rules and silences, the firing list, a timeline per rule, and the notifications
sent. Grafana keeps its alert state history as annotations, which only its alerting pages read, so the module adds
Mimir as a second state history backend: Grafana writes each alert instance that isn't normal as the series
`GRAFANA_ALERTS`, with the rule's title as `alertname`, its labels, and `grafana_alertstate`.

Grafana provisions alerting from files at start only and deletes nothing that drops out of them, so an init
container in its pod compares what this configuration provisions with what Grafana's database says was provisioned
from files before, and has Grafana delete the difference. Only what carries the module's `hl-` prefix: rules made in
the UI stay. A change to the alerting restarts Grafana. `lib.alerts.check` runs the PromQL of the alert rules through
promtool, called as `lib.logs.check` is, on a machine with Alloy and Grafana of this repo; `lib.logs.queries` runs
their LogQL through the pinned Loki.

## VM tests

`nix build -L --no-link .#nixosTests.monitoring` runs both cases on one node.
Use `.#testCases.monitoring.alloy` for log delivery to Loki or
`.#testCases.monitoring.grafana` for dashboard provisioning and PostgreSQL.
