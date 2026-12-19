# The `enable` of the entries modules write into the Grafana and Alloy contracts, and the entries an implementation
# reads: an entry switched off leaves no trace
{ lib }:
{
  enable =
    what:
    lib.mkOption {
      description = "Whether ${what}.";
      type = lib.types.bool;
      default = true;
    };
  enabled = lib.filterAttrs (_: e: e.enable);
}
