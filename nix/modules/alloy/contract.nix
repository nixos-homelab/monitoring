# What modules read and write of Alloy without running it: the targets it scrapes, the logs it parses, and whether it
# runs on the host
{ self, ... }:
{
  homelab.features.alloy-contract =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.homelab.alloy;
      inherit (self.lib) entries;
      inherit
        (import ./_stages.nix {
          inherit lib;
          inherit (cfg) logs;
        })
        allFields
        extractStages
        ;
      monitor =
        { name, config, ... }:
        {
          options = {
            enable = entries.enable "Alloy scrapes the target";
            namespace = lib.mkOption {
              description = "The namespace of the Service to scrape.";
              type = lib.types.str;
              default = name;
              defaultText = lib.literalExpression "name";
            };
            selector = lib.mkOption {
              description = "Labels of the Services to scrape.";
              type = lib.types.attrsOf lib.types.str;
              default."app.kubernetes.io/name" = name;
              defaultText = lib.literalExpression ''{ "app.kubernetes.io/name" = name; }'';
            };
            port = lib.mkOption {
              description = "The name of the Service port with the metrics.";
              type = lib.types.str;
              default = "metrics";
            };
            path = lib.mkOption {
              description = "The path of the metrics, null for /metrics.";
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
            perNode = lib.mkOption {
              description = "Whether the target is one per node, about the node (node-exporter, smartctl): `instance` is then the node's name instead of the pod's address.";
              type = lib.types.bool;
              default = false;
            };
            podPort = lib.mkOption {
              description = ''
                The metrics port of the pods behind the Service, as the container has it. Set, the monitor brings a policy
                of its own, `<name>-metrics`, that lets Alloy reach the pods on this port alone, and `egress` defaults to
                it: Alloy reaches no other port of the workload. Null for targets whose policies are made elsewhere (host
                network, a static policy).
              '';
              type = lib.types.nullOr lib.types.port;
              default = null;
            };
            manifest = lib.mkOption {
              description = ''
                The `homelab.kubernetes.submodules` instance (a `manifest`, `workload`, `deployment` or `daemonset`) the
                `podPort` policy goes into, so it lands in the same manifest as the namespace it needs. Null for a manifest of
                its own, `<name>-metrics-policy`, for targets without an instance (k3s's CoreDNS, objects written straight to
                `services.k3s.manifests`); k3s then applies it on a later pass, once the namespace exists.
              '';
              type = lib.types.nullOr lib.types.str;
              default = config.namespace;
              defaultText = lib.literalExpression "namespace";
            };
            egress = lib.mkOption {
              description = "The policy name whose `cluster.local/<egress>-egress: allow` label lets Alloy reach the target, null for none.";
              type = lib.types.nullOr lib.types.str;
              default = if config.podPort != null then "${name}-metrics" else name;
              defaultText = lib.literalExpression ''if podPort != null then "''${name}-metrics" else name'';
            };
            endpoint = lib.mkOption {
              description = "More of the ServiceMonitor endpoint (scheme, tlsConfig, interval, authorization, ...), merged over what the other options make.";
              type = (pkgs.formats.json { }).type;
              default = { };
            };
          };
        };

      # The generic formats extract every raw field name of the table
      rawNames = lib.unique (lib.concatLists (lib.attrValues allFields));
      logfmtStages =
        source:
        extractStages {
          kind = "logfmt";
          inherit source;
        } rawNames;
      jsonStages = extractStages {
        kind = "json";
        source = null;
      } rawNames;
      # A Go program's records start with a key (logfmt), a klog header, or a panic; the goroutine dump that follows a
      # panic belongs to it
      goFirstline = "^(?:[A-Za-z_][A-Za-z0-9_.-]*=|[IWEF]\\d{4} |panic: |fatal error: )";
      panicStages = ''
        stage.regex {
          expression = "^(?P<message>(?P<level>panic|fatal error): (?s:.*))$"
        }
      '';
      klogStages = ''
        stage.regex {
          expression = "^(?P<level>[IWEF])\\d{4} \\d\\d:\\d\\d:\\d\\d\\.\\d+\\s+(?P<thread>\\d+) (?P<caller>[^\\]]+)\\] (?s)(?P<message>.*)$"
        }
        stage.regex {
          source     = "message"
          expression = "^\"(?P<message>(?:[^\"\\\\]|\\\\.)*)\"\\s*(?P<kv>.*)$"
        }
        ${logfmtStages "kv"}
        stage.template {
          source   = "message"
          template = "{{ Replace .Value \"\\\\\\\"\" \"\\\"\" -1 }}"
        }
      '';

      format = lib.types.submodule {
        options = {
          firstline = lib.mkOption {
            description = ''
              An RE2 regular expression matching the first line of a record. Lines that don't match belong to the record
              before them (a stack trace, a pretty-printed object), up to 500 lines. Null for one record per line.
            '';
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
          decolorize = lib.mkOption {
            description = "Whether to strip ANSI colour codes before parsing.";
            type = lib.types.bool;
            default = false;
          };
          stages = lib.mkOption {
            description = ''
              `loki.process` stages that parse a record. They leave `message` in the extracted map (the line otherwise
              stays whole), `level` with the raw level, and other fields either under their canonical names
              (`homelab.alloy.logs.fields`) or under `f.<raw name>`. A `program` sets the label of that name, for
              containers that run several programs. Match the message with `(?s)` so it keeps the lines of a multiline
              record.
            '';
            type = lib.types.lines;
          };
          fields = lib.mkOption {
            description = ''
              How a source's own `fields` are read from a record of this format: as logfmt or JSON, from the line (source
              null) or an extracted value. Null where the format reads no key-value pairs.
            '';
            type = lib.types.nullOr (
              lib.types.submodule {
                options = {
                  kind = lib.mkOption {
                    description = "How the key-value pairs are written.";
                    type = lib.types.enum [
                      "logfmt"
                      "json"
                    ];
                  };
                  source = lib.mkOption {
                    description = "The extracted value that holds them, or null for the whole line.";
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                  };
                };
              }
            );
            default = null;
          };
          levels = lib.mkOption {
            description = ''
              Raw levels of this format and the canonical level each means, over `homelab.alloy.logs.levels`, compared
              lowercased.
            '';
            type = lib.types.attrsOf (lib.types.listOf lib.types.str);
            default = { };
            example = {
              warning = [ "#" ];
              verbose = [ "-" ];
            };
          };
        };
      };
      example = lib.types.submodule {
        options = {
          lines = lib.mkOption {
            description = "Lines as the source writes them, in order.";
            type = lib.types.listOf lib.types.str;
          };
          labels = lib.mkOption {
            description = "Labels the lines come with, over those of the source (a `namespace` and `container` for a source that matches several).";
            type = lib.types.attrsOf lib.types.str;
            default = { };
          };
          expect = lib.mkOption {
            description = ''
              The records Loki must hold afterwards, in order: `message`, `level`, and optionally `program`,
              `service_name` and `fields` (structured metadata that must be present with these values).
            '';
            type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
          };
        };
      };
      examplesOption = lib.mkOption {
        description = "Lines and the records they must become, run by `lib.logs.check`.";
        type = lib.types.listOf example;
        default = [ ];
      };
      demoteOption = lib.mkOption {
        description = ''
          Messages of this source that say nothing worth their level, by name: a health check, a heartbeat, a line whose
          content is all in fields. They get `level` in place of the one they came with, while `enable`, which follows
          `homelab.alloy.logs.demoteNoise`, is on.
        '';
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              expression = lib.mkOption {
                description = "An RE2 regular expression the whole message matches, after parsing and redaction.";
                type = lib.types.str;
              };
              fields = lib.mkOption {
                description = ''
                  RE2 regular expressions by canonical field name (`error`, `component`, ...): the whole value of each field
                  must match as well, for a message that says little and leaves the rest to its fields.
                '';
                type = lib.types.attrsOf lib.types.str;
                default = { };
                example.error = "error syncing CronJobController .*";
              };
              level = lib.mkOption {
                description = "The level they get: one of the names in `homelab.alloy.logs.levels`.";
                type = lib.types.str;
                default = "debug";
              };
              enable = lib.mkOption {
                description = "Whether these messages get `level`.";
                type = lib.types.bool;
                default = cfg.logs.demoteNoise;
                defaultText = lib.literalExpression "config.homelab.alloy.logs.demoteNoise";
              };
            };
          }
        );
        default = { };
      };
      fieldsOption = lib.mkOption {
        description = ''
          More fields of this source: raw name to canonical name. The canonical name joins the structured metadata only if
          `homelab.alloy.logs.fields` has it.
        '';
        type = lib.types.attrsOf lib.types.str;
        default = { };
      };
    in
    {
      options.homelab.alloy = {
        providedBy = lib.mkOption {
          description = "The modules that run Alloy on this host, each adding its name: what `present` is computed from.";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Alloy runs on this host, read-only: true where the Alloy module is on.";
          type = lib.types.bool;
          readOnly = true;
          default = cfg.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.alloy.providedBy != [ ]";
        };
        nodeTargets = lib.mkOption {
          description = ''
            Exporters running on the hosts themselves (NixOS services, not pods), scraped by the Alloy of each node at its
            node's address and this port, with `job` the name and `instance` and `node` the node's name. Alloy carries the
            target's egress label, `cluster.local/<name>-egress: allow`, which the CNI module turns into egress to the
            hosts on that port. Like the monitors, scraped exactly where Alloy runs and the entry is enabled.
          '';
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                enable = entries.enable "Alloy scrapes the exporter";
                port = lib.mkOption {
                  description = "The port the exporter listens on, on every node.";
                  type = lib.types.port;
                };
              };
            }
          );
          default = { };
        };
        monitors = lib.mkOption {
          description = ''
            What Alloy scrapes, a ServiceMonitor each. A module with metrics sets its own here (importing this module) and
            gets scraped exactly where Alloy runs and the entry is enabled. Every target gets a `node` label, the node of
            the pod behind it; the rest are the operator's (`namespace`, `service`, `pod`, `container`, `endpoint`, `job`,
            `instance`), and a target's own labels of those names are kept as `exported_<name>`.
          '';
          type = lib.types.attrsOf (lib.types.submodule monitor);
          default = { };
        };
        logs = {
          enable = lib.mkEnableOption "shipping the pods' and the journal's logs to Loki; the Loki module turns it on";
          levels = lib.mkOption {
            description = ''
              The canonical levels and the raw levels each stands for, compared lowercased. A record's level is one of these
              names, `defaultLevel` for a record without a level, or `unknown` for a raw level the table lacks; a format adds
              raw levels of its own in its `levels`.
            '';
            type = lib.types.attrsOf (lib.types.listOf lib.types.str);
            default = {
              error = [
                "err"
                "eror"
                "e"
                "fatal"
                "f"
                "fatl"
                "crit"
                "critical"
                "alert"
                "emerg"
                "emergency"
                "panic"
                "severe"
                "ftl"
              ];
              warning = [
                "warn"
                "wrn"
                "w"
                "wa"
              ];
              info = [
                "inf"
                "i"
                "information"
                "informational"
                "notice"
                "log"
              ];
              verbose = [
                "verb"
                "vrb"
              ];
              debug = [
                "dbg"
                "dbug"
                "d"
                "trace"
                "trc"
              ];
            };
          };
          fields = lib.mkOption {
            description = ''
              The canonical field names and the raw names formats find them under. These, and only these, become structured
              metadata (Alloy seeds an entry's labels into the extracted map, so no catch-all can tell fields from labels);
              `keepRaw` keeps the rest.
            '';
            type = lib.types.attrsOf (lib.types.listOf lib.types.str);
            default = {
              component = [
                "component"
                "logger"
                "module"
                "name"
                "context"
                "log.pkg"
                "target"
                "subsys"
                "subsystem"
              ];
              caller = [
                "caller"
                "file"
              ];
              error = [
                "error"
                "err"
                "exception"
              ];
              pid = [ "pid" ];
              thread = [
                "thread"
                "tid"
              ];
              request_id = [
                "request_id"
                "requestId"
                "request-id"
                "reqId"
                "req_id"
                "traceID"
              ];
              trace_id = [
                "trace_id"
                "traceId"
                "trace-id"
              ];
              user = [
                "user"
                "user_id"
                "userId"
                "username"
              ];
              method = [ "method" ];
              path = [
                "path"
                "url"
                "uri"
              ];
              status = [
                "status"
                "status_code"
                "statusCode"
              ];
              duration = [
                "duration"
                "elapsed"
                "took"
                "responseTime"
                "duration_ms"
              ];
              remote_addr = [
                "remote_addr"
                "remote-address"
                "remoteAddress"
                "client_ip"
                "remote"
              ];
            };
          };
          demoteNoise = lib.mkOption {
            description = ''
              Whether the messages the sources' `demote` name get their lower level (debug, mostly): the default of every
              demotion's `enable`. Off, every message keeps the level it came with.
            '';
            type = lib.types.bool;
            default = true;
          };
          formats = lib.mkOption {
            description = ''
              Parsers by name. This module has the generic ones (logfmt, json, klog, go, golog, nest, plain), a module
              that imports it can read them, and a module adds the dialects of its apps next to them.
            '';
            type = lib.types.attrsOf format;
            default = { };
          };
          pods = lib.mkOption {
            description = ''
              Containers and the format of their lines, set by the module that runs them. A container no enabled entry names
              gets a generic format by the look of each line, and no multiline records.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    enable = entries.enable "Alloy parses the containers' lines by this entry, in place of a generic format";
                    namespace = lib.mkOption {
                      description = "The pods' namespace, null for any.";
                      type = lib.types.nullOr lib.types.str;
                      default = name;
                      defaultText = lib.literalExpression "name";
                    };
                    container = lib.mkOption {
                      description = "The container's name.";
                      type = lib.types.str;
                      default = name;
                      defaultText = lib.literalExpression "name";
                    };
                    containerPattern = lib.mkOption {
                      description = "A regular expression (RE2) the container's name matches in full, in place of `container`.";
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    format = lib.mkOption {
                      description = "The name of the format in `homelab.alloy.logs.formats`.";
                      type = lib.types.str;
                    };
                    service = lib.mkOption {
                      description = "The `service_name` label, null for the pod's `app.kubernetes.io/name` or its container.";
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    program = lib.mkOption {
                      description = "The `program` label, null for the container's name or what the format extracts.";
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    fields = fieldsOption;
                    demote = demoteOption;
                    examples = examplesOption;
                  };
                }
              )
            );
            default = { };
          };
          journal = lib.mkOption {
            description = ''
              Programs in the journal (`SYSLOG_IDENTIFIER`, else the command) and the format of their messages. Programs no
              enabled entry names get a generic format by the look of each message, and the level of their priority.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    enable = entries.enable "Alloy parses the program's messages by this entry, in place of a generic format";
                    program = lib.mkOption {
                      description = "The `SYSLOG_IDENTIFIER`, or the command where a program sets none.";
                      type = lib.types.str;
                      default = name;
                      defaultText = lib.literalExpression "name";
                    };
                    format = lib.mkOption {
                      description = "The name of the format in `homelab.alloy.logs.formats`.";
                      type = lib.types.str;
                    };
                    service = lib.mkOption {
                      description = "The `service_name` label, null for the unit without `.service`, or the program.";
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    fields = fieldsOption;
                    demote = demoteOption;
                    examples = examplesOption;
                  };
                }
              )
            );
            default = { };
          };
        };
      };
      config.homelab.alloy.logs.formats = {
        logfmt = {
          firstline = goFirstline;
          stages = logfmtStages null;
          fields = {
            kind = "logfmt";
            source = null;
          };
        };
        json = {
          stages = jsonStages;
          fields = {
            kind = "json";
            source = null;
          };
          # pino and bunyan
          levels = {
            debug = [
              "10"
              "20"
            ];
            info = [ "30" ];
            warning = [ "40" ];
            error = [
              "50"
              "60"
            ];
          };
        };
        # klog: I1118 15:56:56.403668       1 warnings.go:107] "message" key="value" ..., or an unquoted message
        klog = {
          firstline = goFirstline;
          stages = klogStages;
          fields = {
            kind = "logfmt";
            source = "kv";
          };
        };
        # Go programs that log through klog (client-go) and logfmt both
        go = {
          firstline = goFirstline;
          stages = logfmtStages null + klogStages + panicStages;
          levels.error = [ "fatal error" ];
          fields = {
            kind = "logfmt";
            source = null;
          };
        };
        # Go's log package with a level word, as slog's default handler writes it: 2026/11/18 07:22:06 INFO message
        golog.stages = ''
          stage.regex {
            expression = "^\\d{4}/\\d\\d/\\d\\d \\d\\d:\\d\\d:\\d\\d (?:\\[(?P<level>[A-Z]+)\\]|(?P<level2>[A-Z]+)) (?P<message>.*)$"
          }
          stage.template {
            source   = "level"
            template = "{{ with index . \"level\" }}{{ . }}{{ else }}{{ with index . \"level2\" }}{{ . }}{{ end }}{{ end }}"
          }
        '';
        # NestJS' ConsoleLogger: [Nest] 14  - 11/18/2026, 5:05:09 PM   ERROR [Context] message, coloured, a stack after
        nest = {
          firstline = "^(?:\\x1b\\[[0-9;]*m)*\\[Nest\\] ";
          decolorize = true;
          stages = ''
            stage.regex {
              expression = "^\\[Nest\\] (?P<pid>\\d+)\\s+-\\s+\\S+ [\\d:]+ [AP]M\\s+(?P<level>[A-Z]+) \\[(?P<component>[^\\]]+)\\] (?s)(?P<message>.*)$"
            }
          '';
        };
        plain.stages = ''
          stage.template {
            source   = "message"
            template = "{{ .Entry }}"
          }
        '';
      };
    };
}
