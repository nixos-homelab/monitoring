# Whether Mimir runs on the host, for the modules that send it data or read from it without running it
{
  homelab.features.mimir-contract =
    { lib, config, ... }:
    let
      cfg = config.homelab.mimir;
    in
    {
      options.homelab.mimir = {
        providedBy = lib.mkOption {
          description = "Modules that run Mimir on this host, each adding its name where it is on";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Mimir runs on this host";
          type = lib.types.bool;
          default = cfg.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.mimir.providedBy != [ ]";
          readOnly = true;
        };
      };
    };
}
