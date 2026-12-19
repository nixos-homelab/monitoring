# Read tools only, as a Viewer. Grafana trusts the login headers of whatever reaches it (auth.proxy), so read-only
# holds by what the server sends
{
  homelab.features.grafana =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      # Left out: api, a raw request to any endpoint that --disable-write doesn't cover, and the tools of Grafana Cloud
      server = pkgs.writeShellApplication {
        name = "grafana-mcp";
        runtimeInputs = [ pkgs.mcp-grafana ];
        text = ''
          export GRAFANA_URL=$HOMELAB_MCP_URL
          GRAFANA_EXTRA_HEADERS=$(printf '{"X-WEBAUTH-USER":"%s","X-WEBAUTH-ROLE":"Viewer"}' "$HOMELAB_MCP_USER")
          export GRAFANA_EXTRA_HEADERS
          exec mcp-grafana -t stdio --disable-write --usage-stats=disabled \
            --enabled-tools search,datasource,prometheus,loki,alerting,dashboard,folder,navigation,annotations
        '';
      };
    in
    {
      config.homelab.mcp.servers.grafana = {
        running = config.homelab.grafana.enable;
        package = server;
        service.port = 3000;
      };
    };
}
