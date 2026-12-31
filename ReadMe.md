# Pi

Pi coding agent CLI and Pi Roam server, packaged for Nix and runnable in a
native NixOS container.

Linux only (`x86_64-linux`, `aarch64-linux`); macOS support is future work.

## What the flake provides

| Output | Description |
| --- | --- |
| `packages.<system>.pi` | The Pi coding agent CLI, re-exported from the pinned upstream flake. |
| `packages.<system>.pi-roam` | The Pi Roam server (web UI), built from npm with `buildNpmPackage`. |
| `apps.<system>.pi` / `apps.<system>.pi-roam` | `nix run` entry points for both. |
| `nixosModules.default` | The `services.pi` module: one systemd-nspawn container (`containers."pi-<name>"`) per instance under `services.pi.instances.<name>`, each running the Pi Roam server. |

## Using it

Add this flake as an input (e.g. `git+file:///path/to/flakes/pi` for a local
checkout), import the module and define an instance:

```nix
imports = [ inputs.pi.nixosModules.default ];

services.pi = {
  # Container veth addresses: instance i gets host <base>.(2i+1),
  # local <base>.(2i+2).
  addressBase = "192.168.200";

  instances.username = rec {
    user = "username"; # host user whose identity the container mirrors
    port = 8799; # host port of the Roam UI

    # Roam admits exactly this Host header — including the port, which
    # browsers send for non-standard ports; a portless value 403s every
    # browser request. Without it the UI stays loopback-only inside the
    # container.
    publicHost = "192.168.0.1:${toString port}";

    # Name of the Pi this instance runs (`pi-roam server --pi <name>`);
    # null (the default) runs the default Pi, named `default`. Only needed
    # for instances over different host paths; instances sharing one host
    # user must have distinct names (an assertion enforces this), e.g.:
    # piName = "work";

    # Any further host directories to mount, e.g. a host git config.
    bindMounts = [
      {
        hostPath = "/home/username/.config/git";
        containerPath = "/home/pi/.config/git";
        readOnly = true;
      }
    ];

    # Packages added to the container's systemPackages beyond the Pi CLI,
    # Roam and git — e.g. delta, when a mounted host git config uses it
    # as core.pager.
    extraPackages = [ pkgs.delta ];
  };
};
```

Rebuild the system: the container `pi-username` and the `pi-roam` service inside
it start automatically. The container reads the Pi configuration (including
`models.json`) from the host user's standard directories, bind-mounted into
the container's home.

## First start: sign in to the Pi Roam UI

The sign-in link is generated inside the container, as the `pi` user — the
server's state and the Pi directories live under `/home/pi`, so running the
command as root would look in the wrong place:

```bash
machinectl shell pi@pi-username -- /run/current-system/sw/bin/pi-roam login
```

- `pi-username` is `pi-` plus the instance name (`instances.username` above).
- `/run/current-system/sw/bin/pi-roam` is the container's stable path for the
  server CLI (it is part of the container's `environment.systemPackages`).

The command prints the owner link — and, when the instance sets `publicHost`,
a second line `or through the proxy: https://<publicHost>/_pi-roam/sign-in/owner/#…`.
Open the proxy line in a browser; the loopback line is reachable only from
inside the container. The token works **once** and is valid for **10 minutes**
— run the command again for a fresh link.

With a TLS-terminating reverse proxy in front of the container (the
`publicHost` case), the proxy URL is `https`. If the proxy uses a self-signed
certificate (e.g. Caddy's internal CA), accept the browser warning or install
the CA's root certificate once per device.

## Pi CLI

Shell into the container as the `pi` user — that user's home holds the
bind-mounted Pi configuration — and run `pi`:

```bash
machinectl shell pi@pi-username
pi
```

## Debugging the container

For a root shell inside the running container — logs, service state, or
anything that needs root:

```bash
sudo nixos-container root-login pi-username
```

Leave with `exit` or Ctrl-D. For day-to-day use prefer the `pi` user form
above: the Pi/Roam state lives under `/home/pi`.
