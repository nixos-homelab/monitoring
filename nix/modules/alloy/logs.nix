# Logs: Alloy tails the pods of its node and the node's journal, parses each line with the format its source names, and
# writes it to Loki as one record per log record: the message alone as the line, a canonical level, fields under
# canonical names as structured metadata, and labels saying which application and program wrote it
{ self, ... }:
{
  homelab.features.alloy =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.homelab.alloy.logs;
      pods = self.lib.entries.enabled cfg.pods;
      journal = self.lib.entries.enabled cfg.journal;
      inherit
        (import ./_stages.nix {
          inherit lib;
          logs = cfg;
        })
        str
        obj
        rawPrefix
        allFields
        extractStages
        ;

      levelTemplate =
        extra:
        let
          table = lib.zipAttrsWith (_: lib.concatLists) [
            (lib.mapAttrs (name: raws: [ name ] ++ raws) cfg.levels)
            extra
          ];
          branches = lib.mapAttrsToList (
            canonical: raws:
            "has $l (list ${
              lib.concatMapStringsSep " " (r: str (lib.toLower r)) (lib.unique raws)
            })}}${canonical}"
          ) table;
        in
        # A missing level leaves .Value out; the template then fails and the key stays missing, set to unknown later
        "{{- $l := ToLower (TrimSpace .Value) -}}{{- if ${lib.concatStringsSep "{{ else if " branches}{{ else }}unknown{{ end -}}";

      # The stages of a format and its source, wrapped in a match on the source's labels
      sourceStages =
        {
          selector,
          format,
          service ? null,
          program ? null,
          extraFields ? { },
        }:
        let
          f = cfg.formats.${format};
        in
        ''
          stage.match {
            selector = ${str selector}
            ${lib.optionalString (f.firstline != null) ''
              stage.multiline {
                firstline     = ${str f.firstline}
                max_wait_time = "3s"
                max_lines     = 500
              }
            ''}
            ${lib.optionalString f.decolorize "stage.decolorize {}"}
            ${f.stages}
            ${lib.optionalString (extraFields != { } && f.fields != null) (
              extractStages f.fields (lib.attrNames extraFields)
            )}
            ${lib.concatStrings (
              lib.mapAttrsToList (raw: canonical: ''
                stage.template {
                  source   = ${str canonical}
                  template = ${str ''{{ with index . "${canonical}" }}{{ . }}{{ else }}{{ with index . "${rawPrefix}${raw}" }}{{ . }}{{ end }}{{ end }}''}
                }
              '') extraFields
            )}
            stage.template {
              source   = "level"
              template = ${str levelOrRaw}
            }
            stage.template {
              source   = "level"
              template = ${str (levelTemplate f.levels)}
            }
            stage.static_labels {
              values = ${
                obj (
                  {
                    parsed = format;
                  }
                  // lib.optionalAttrs (service != null) { service_name = service; }
                  // lib.optionalAttrs (program != null) { program = program; }
                )
              }
            }
          }
        '';

      # Canonical fields from the names formats left them under: the canonical name first, then each raw name
      normalizeStages = lib.concatStrings (
        lib.mapAttrsToList (
          canonical: raws:
          let
            chain = lib.foldr (
              raw: rest: ''{{ with index . "${rawPrefix}${raw}" }}{{ . }}{{ else }}${rest}{{ end }}''
            ) "" raws;
          in
          ''
            stage.template {
              source   = ${str canonical}
              template = ${str ''{{ with index . "${canonical}" }}{{ . }}{{ else }}${chain}{{ end }}''}
            }
          ''
        ) allFields
      );
      metadataFields = lib.attrNames cfg.fields;
      levelChain = lib.foldr (
        raw: rest: ''{{ with index . "${rawPrefix}${raw}" }}{{ . }}{{ else }}${rest}{{ end }}''
      ) "" allFields.level;
      levelOrRaw = ''{{ with index . "level" }}{{ . }}{{ else }}${levelChain}{{ end }}'';

      finishStages = ''
        ${normalizeStages}
        // A format that found no level leaves the journal's priority, or nothing: then the default
        stage.template {
          source   = "level"
          template = "{{ with index . \"level\" }}{{ . }}{{ else }}{{ with index . \"priority\" }}{{ . }}{{ else }}${cfg.defaultLevel}{{ end }}{{ end }}"
        }
        stage.template {
          source   = "level"
          template = ${str (levelTemplate { })}
        }
        stage.template {
          source   = "message"
          template = "{{ with index . \"message\" }}{{ TrimRight . \"\\n\\r \" }}{{ else }}{{ TrimRight $.Entry \"\\n\\r \" }}{{ end }}"
        }
        // Messages their source demotes, by the final message
        ${demoteStages}
        ${lib.optionalString cfg.keepRaw ''
          stage.template {
            source   = "raw"
            template = "{{ with index . \"message\" }}{{ if ne . (TrimRight $.Entry \"\\n\\r \") }}{{ TrimRight $.Entry \"\\n\\r \" }}{{ end }}{{ end }}"
          }
        ''}
        stage.labels {
          values = { level = "", program = "", service_name = "" }
        }
        stage.structured_metadata {
          values = ${obj (lib.genAttrs (metadataFields ++ lib.optional cfg.keepRaw "raw") (n: n))}
        }
        stage.output {
          source = "message"
        }
        stage.label_drop {
          values = ["parsed", "priority"]
        }
      '';
      # The labels of a pod source's lines, and of a journal source's
      podMatchers =
        s:
        [ ''source="pod"'' ]
        ++ lib.optional (s.namespace != null) "namespace=${str s.namespace}"
        ++ [
          (
            if s.containerPattern != null then
              "container=~${str s.containerPattern}"
            else
              "container=${str s.container}"
          )
        ];
      journalMatchers = s: [
        ''source="journal"''
        "program=${str s.program}"
      ];
      podSources = lib.concatStrings (
        lib.mapAttrsToList (
          _: s:
          sourceStages {
            # The first source that matches parses the line
            selector = "{${lib.concatStringsSep ", " (podMatchers s ++ [ ''parsed=""'' ])}}";
            inherit (s)
              format
              service
              program
              ;
            extraFields = s.fields;
          }
        ) pods
      );
      journalSources = lib.concatStrings (
        lib.mapAttrsToList (
          _: s:
          sourceStages {
            selector = "{${lib.concatStringsSep ", " (journalMatchers s ++ [ ''parsed=""'' ])}}";
            inherit (s) format service;
            extraFields = s.fields;
          }
        ) journal
      );
      # The sources' enabled demotions, each a match on its source's labels: a regex on the final message and one on each
      # field it names mark the record, a template lowers its level when all of them did. Each demotion marks under keys of
      # its own, so one can't set off another's level
      demotions = lib.concatLists (
        lib.mapAttrsToList (
          _: s:
          map (d: d // { matchers = podMatchers s; }) (
            lib.attrValues (lib.filterAttrs (_: d: d.enable) s.demote)
          )
        ) pods
        ++ lib.mapAttrsToList (
          _: s:
          map (d: d // { matchers = journalMatchers s; }) (
            lib.attrValues (lib.filterAttrs (_: d: d.enable) s.demote)
          )
        ) journal
      );
      demoteStages = lib.concatStrings (
        lib.imap0 (
          i: d:
          let
            mark = "demote_${toString i}";
            fieldMarks = lib.imap0 (j: field: {
              inherit field;
              key = "${mark}_${toString j}";
            }) (lib.attrNames d.fields);
            marked = lib.concatMapStrings (k: " (index . ${str k})") ([ mark ] ++ map (f: f.key) fieldMarks);
          in
          ''
            stage.match {
              selector = ${str "{${lib.concatStringsSep ", " d.matchers}}"}
              stage.regex {
                source     = "message"
                expression = ${str "(?s)(?P<${mark}>^(?:${d.expression})$)"}
              }
              ${lib.concatMapStrings (f: ''
                stage.regex {
                  source     = ${str f.field}
                  expression = ${str "(?s)(?P<${f.key}>^(?:${d.fields.${f.field}})$)"}
                }
              '') fieldMarks}
              stage.template {
                source   = "level"
                template = ${str ''{{ if and${marked} }}${d.level}{{ else }}{{ .Value }}{{ end }}''}
              }
            }
          ''
        ) demotions
      );
      # Lines of pods no module describes: the shape of the line picks a generic format
      fallbackStages = source: ''
        ${sourceStages {
          selector = ''{source="${source}", parsed=""} |~ "^\\s*\\{"'';
          format = "json";
        }}
        ${sourceStages {
          selector = ''{source="${source}", parsed=""} |~ "^[IWEF]\\d{4} \\d\\d:\\d\\d:\\d\\d"'';
          format = "klog";
        }}
        ${sourceStages {
          selector = ''{source="${source}", parsed=""} |~ "(^|\\s)(level|lvl)=\\S"'';
          format = "logfmt";
        }}
        ${sourceStages {
          selector = ''{source="${source}", parsed=""}'';
          format = "plain";
        }}
      '';

      # Secrets out of the line before anything parses it, so neither the message nor `raw` keeps them
      redactStages = lib.concatMapStrings (expression: ''
        stage.replace {
          expression = ${str expression}
          replace    = ${str cfg.redact.replacement}
        }
      '') cfg.redact.expressions;

      # The processing alone, from labelled entries to Loki: what the tests run
      pipeline = ''
        // The pod name changes with every rollout and job run: metadata, not a label
        loki.process "pod_metadata" {
          forward_to = [loki.process.pods.receiver]
          stage.structured_metadata {
            values = { pod = "" }
          }
        }
        loki.process "pods" {
          forward_to = [loki.write.loki.receiver]
          // The API server hands each line over with its newline, where a format's `$` would fail to match
          stage.replace {
            expression = "(\\r?\\n)$"
            replace    = ""
          }
          ${redactStages}
          ${podSources}
          ${fallbackStages "pod"}
          ${finishStages}
        }
        loki.process "journal" {
          forward_to = [loki.write.loki.receiver]
          ${redactStages}
          ${journalSources}
          ${fallbackStages "journal"}
          ${finishStages}
        }
      '';

      # Where the entries come from, with the labels the pipeline expects
      sources = ''
        // The containers of the pods on this node, through the API server. Each container's ports are targets of their own;
        // without the port labels they hash alike and are tailed once
        discovery.relabel "pod_logs" {
          targets = discovery.kubernetes.pods.targets
          rule {
            source_labels = ["__meta_kubernetes_pod_node_name"]
            regex         = sys.env("HOSTNAME")
            action        = "keep"
          }
          rule {
            target_label = "source"
            replacement  = "pod"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_node_name"]
            target_label  = "node"
          }
          rule {
            source_labels = ["__meta_kubernetes_namespace"]
            target_label  = "namespace"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_name"]
            target_label  = "pod"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_container_name"]
            target_label  = "container"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_container_name"]
            target_label  = "program"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_container_name"]
            target_label  = "service_name"
          }
          rule {
            source_labels = ["__meta_kubernetes_pod_label_app_kubernetes_io_name"]
            regex         = "(.+)"
            target_label  = "service_name"
          }
        }
        loki.source.kubernetes "pods" {
          targets    = discovery.relabel.pod_logs.output
          forward_to = [loki.process.pod_metadata.receiver]
        }
        loki.relabel "journal" {
          forward_to = []
          rule {
            target_label = "source"
            replacement  = "journal"
          }
          rule {
            target_label = "node"
            replacement  = sys.env("HOSTNAME")
          }
          rule {
            source_labels = ["__journal__systemd_unit"]
            target_label  = "unit"
          }
          rule {
            source_labels = ["__journal__comm"]
            target_label  = "program"
          }
          rule {
            source_labels = ["__journal_syslog_identifier"]
            regex         = "(.+)"
            target_label  = "program"
          }
          rule {
            source_labels = ["program"]
            target_label  = "service_name"
          }
          rule {
            source_labels = ["__journal__systemd_unit"]
            regex         = "(.+?)(\\.service)?"
            target_label  = "service_name"
          }
          rule {
            source_labels = ["__journal_priority_keyword"]
            target_label  = "priority"
          }
        }
        loki.source.journal "journal" {
          path          = "/var/log/journal"
          max_age       = "12h"
          relabel_rules = loki.relabel.journal.rules
          forward_to    = [loki.process.journal.receiver]
        }
        loki.write "loki" {
          endpoint {
            url = ${str cfg.url}
          }
        }
      '';
    in
    {
      options.homelab.alloy.logs = {
        url = lib.mkOption {
          description = "Loki's push endpoint.";
          type = lib.types.str;
          default = "http://loki.loki:3100/loki/api/v1/push";
        };
        defaultLevel = lib.mkOption {
          description = ''
            The level of a record that has none of its own: no level in the line and, on the journal, no priority. One of
            the names in `levels`.
          '';
          type = lib.types.str;
          default = "info";
        };
        redact = {
          expressions = lib.mkOption {
            description = ''
              Regular expressions (RE2) for secrets in log lines, of pods and the journal alike: each capture group is
              replaced with `replacement` before the line is parsed. The defaults catch API keys, tokens and passwords in
              URL queries (`?apikey=...`, the way the *Arr apps log their requests, and `&api=...` in RSS feed URLs as
              SABnzbd logs them) and in `X-Api-Key` and `X-Plex-Token`
              headers.
            '';
            type = lib.types.listOf lib.types.str;
            default = [
              "(?i)[?&](?:api|api_?key|api_?token|access_token|token|x-plex-token|passkey|password|pass)=([^&\\s\"']+)"
              "(?i)\\bx-(?:api-key|plex-token): *([^\\s\"']+)"
            ];
          };
          replacement = lib.mkOption {
            description = "What a secret becomes.";
            type = lib.types.str;
            default = "(removed)";
          };
        };
        keepRaw = lib.mkOption {
          description = "Whether a record keeps its original text as metadata `raw` when its message is something else.";
          type = lib.types.bool;
          default = true;
        };
        pipeline = lib.mkOption {
          description = "The generated `loki.process` components, read-only: what `lib.logs.check` runs.";
          type = lib.types.lines;
          readOnly = true;
        };
        sources = lib.mkOption {
          description = "The generated source components, read-only.";
          type = lib.types.lines;
          readOnly = true;
        };
      };
      config = {
        homelab.alloy.logs = {
          inherit pipeline sources;
          pods = lib.mkIf config.homelab.alloy.enable {
            alloy = {
              format = "go";
              # client-go passes on the API server's warning on every watch of Endpoints
              demote.endpoints-deprecated.expression = "Warning: v1 Endpoints is deprecated in v1\\.\\d+\\+; use discovery\\.k8s\\.io/v1 EndpointSlice";
              examples = [
                # The redaction, which applies to every line
                {
                  lines = [
                    ''ts=2026-11-19T04:55:02Z level=warn msg="GET http://prowlarr.prowlarr:9696/6/api?t=tvsearch&apikey=0123456789abcdef0123456789abcdef&offset=0: 429"''
                    ''ts=2026-11-19T04:55:03Z level=warn msg="request with X-Plex-Token: abcDEF123 failed"''
                    ''ts=2026-11-22T19:20:01Z level=info msg="fetched https://rss.example.org/rss.php?user=me&api=SRVxABCdef123&del=1"''
                  ];
                  expect = [
                    {
                      message = "GET http://prowlarr.prowlarr:9696/6/api?t=tvsearch&apikey=(removed)&offset=0: 429";
                      level = "warning";
                    }
                    {
                      message = "request with X-Plex-Token: (removed) failed";
                      level = "warning";
                    }
                    {
                      message = "fetched https://rss.example.org/rss.php?user=me&api=(removed)&del=1";
                      level = "info";
                    }
                  ];
                }
                {
                  lines = [
                    ''ts=2026-11-18T16:39:52.314047301Z level=warn msg="failed to report usage" err="5 errors: Post \"https://stats.grafana.org/alloy-usage-report\": context deadline exceeded"''
                    ''I1118 15:56:56.403668       1 warnings.go:107] "Warning: v1 Endpoints is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice"''
                    ''E1118 07:23:16.226150       1 indexers.go:67] "unable to fetch certificate" err="Certificate.cert-manager.io \"flood-tls\" not found" logger="cert-manager"''
                    "panic: runtime error: invalid memory address or nil pointer dereference"
                    "[signal SIGSEGV: segmentation violation code=0x1 addr=0x0 pc=0x1a2b3c]"
                    ""
                    "goroutine 1 [running]:"
                    "main.main()"
                    "\t/src/alloy/main.go:42 +0x1d"
                    ''ts=2026-11-18T16:40:00.000000000Z level=info msg="starting"''
                  ];
                  expect = [
                    {
                      message = "failed to report usage";
                      level = "warning";
                      program = "alloy";
                      fields.error = ''5 errors: Post "https://stats.grafana.org/alloy-usage-report": context deadline exceeded'';
                    }
                    {
                      message = "Warning: v1 Endpoints is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice";
                      # Demoted
                      level = "debug";
                      fields.caller = "warnings.go:107";
                    }
                    {
                      message = "unable to fetch certificate";
                      level = "error";
                      fields = {
                        caller = "indexers.go:67";
                        error = ''Certificate.cert-manager.io "flood-tls" not found'';
                        component = "cert-manager";
                      };
                    }
                    {
                      message = lib.concatStringsSep "\n" [
                        "panic: runtime error: invalid memory address or nil pointer dereference"
                        "[signal SIGSEGV: segmentation violation code=0x1 addr=0x0 pc=0x1a2b3c]"
                        ""
                        "goroutine 1 [running]:"
                        "main.main()"
                        "\t/src/alloy/main.go:42 +0x1d"
                      ];
                      level = "error";
                    }
                    {
                      message = "starting";
                      level = "info";
                    }
                  ];
                }
                # As the API server hands them over, with their newline; a line without a level gets the default
                {
                  lines = [ "ts=2026-11-18T16:40:00.000000000Z msg=\"no level here\"\n" ];
                  expect = [
                    {
                      message = "no level here";
                      level = "info";
                    }
                  ];
                }
              ];
            };
            config-reloader = {
              namespace = "alloy";
              format = "logfmt";
              examples = [
                {
                  lines = [
                    ''ts=2026-11-18T07:22:03.596484291Z level=info caller=reloader.go:282 msg="reloading via HTTP"''
                  ];
                  expect = [
                    {
                      message = "reloading via HTTP";
                      level = "info";
                      program = "config-reloader";
                      fields.caller = "reloader.go:282";
                    }
                  ];
                }
              ];
            };
          };
          # PID 1 and the units without a format of their own: the message as it is, the level of the priority
          journal.systemd = lib.mkIf config.homelab.alloy.enable {
            format = "plain";
            examples = [
              {
                lines = [ "Starting k3s service..." ];
                expect = [
                  {
                    message = "Starting k3s service...";
                    level = "info";
                    program = "systemd";
                  }
                ];
              }
              # A trailing newline is no reason to keep the line as raw
              {
                lines = [ "Reached target Multi-User System.\n" ];
                expect = [
                  {
                    message = "Reached target Multi-User System.";
                    fields.raw = null;
                  }
                ];
              }
            ];
          };
        };
      };
    };
}
