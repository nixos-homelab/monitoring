{ inputs, ... }:
{
  imports = [ inputs.homelab-storage.nixosModules.postgresql ];
}
