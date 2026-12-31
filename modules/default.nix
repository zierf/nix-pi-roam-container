# NixOS module entry point.
#
# Provides the `services.pi` options and generates one systemd-nspawn
# container (`containers."pi-<name>"`) per instance under
# `services.pi.instances.<name>`.
{
  imports = [ ./pi-container.nix ];
}
