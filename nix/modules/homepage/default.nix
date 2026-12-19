{ inputs, ... }:
{
  homelab.features.homepage =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      hllib = inputs.homelab-shared.lib;
    in
    {
      imports = [ inputs.homelab-shared.nixosModules.homepage-contract ];
      options.homelab.homepage.sections.Monitoring = lib.mkOption {
        description = "Layout of the monitoring section";
        type = hllib.homepage.sectionOption;
      };
    };
}
