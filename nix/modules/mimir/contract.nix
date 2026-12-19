# Whether Mimir runs on the host, for the modules that send it data or read from it without running it
{
  homelab.features.mimir-contract =
    { lib, config, ... }:
    {
      options.homelab.mimir = {
        providedBy = lib.mkOption {
          description = "The modules that run Mimir on this host, each adding its name: what `present` is computed from.";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether Mimir runs on this host, read-only: true where the Mimir module is on.";
          type = lib.types.bool;
          readOnly = true;
          default = config.homelab.mimir.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.mimir.providedBy != [ ]";
        };
      };
    };
}
