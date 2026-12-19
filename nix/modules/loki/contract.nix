# Whether Loki runs on the host, for the modules that send it data or read from it without running it
{ ... }:
{ lib, config, ... }:
{
  key = "${toString __curPos.file}#modules.nixos.loki-contract";
  options.homelab.loki = {
    providedBy = lib.mkOption {
      description = "The modules that run Loki on this host, each adding its name: what `present` is computed from.";
      type = lib.types.listOf lib.types.str;
      default = [ ];
      internal = true;
    };
    present = lib.mkOption {
      description = "Whether Loki runs on this host, read-only: true where the Loki module is on.";
      type = lib.types.bool;
      readOnly = true;
      default = config.homelab.loki.providedBy != [ ];
      defaultText = lib.literalExpression "config.homelab.loki.providedBy != [ ]";
    };
  };
}
