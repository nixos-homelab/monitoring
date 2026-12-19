# Overview dashboards put together from the modules: each module's grafana.nix adds its panels to a board here, so a
# board shows what the enabled modules have. The panels go onto one grid, packed in order, without rows
{ self, ... }:
{
  lib,
  config,
  ...
}:
let
  cfg = config.homelab.grafana.overviews;
  g = self.lib.grafana;
  byOrder =
    attrs:
    lib.sort (a: b: if a.order == b.order then a.name < b.name else a.order < b.order) (
      lib.mapAttrsToList (name: v: v // { inherit name; }) attrs
    );
in
{
  config = lib.mkIf config.homelab.grafana.enable {
    homelab.grafana.dashboards = lib.mapAttrs (name: o: {
      dashboard = g.dashboard {
        inherit name;
        inherit (o) title description;
        tags = [ "homelab" ];
        variables = lib.attrValues o.variables;
        annotations = lib.attrValues o.annotations;
        links = [
          (g.link {
            title = "Homelab";
            tags = [ "homelab" ];
            asDropdown = true;
            includeVars = false;
          })
        ];
        layout =
          let
            sorted = byOrder o.panels;
            tiles = g.strip { } (lib.filter (p: p.order < 100) sorted);
          in
          {
            kind = "GridLayout";
            spec.items =
              tiles.items ++ (g.packBelow tiles.y (lib.filter (p: p.order >= 100) sorted)).spec.items;
          };
      };
    }) (lib.filterAttrs (_: o: o.panels != { }) cfg);
  };
}
