- date: 2026-12-31

## Plugin Paths

Containers run ephemeral: only bind-mounted paths survive a container reset.
Plugins (any code a Pi Roam install loads from a folder) must therefore live
under a mounted path. The location Pi Roam itself provides for this is the
owner's plugin folders under `~/.config/pi`, which the module mounts as the
`config` Pi dir:

- `~/.config/pi/plugins/` – family folder: every Pi of the user's home loads
  it automatically (no source entry needed, one folder per plugin). **Chosen
  location for third-party plugins.**
- `~/.config/pi/server/<pi-name>/plugins/` – this Pi's own folder; only
  relevant with more than one instance of the same user, wins on a name clash
  with the family folder.

Locations that work but are not the intended mechanism:

- Any host directory mounted via `services.pi.instances.<name>.bindMounts`
  (e.g. `~/workspaces`, which still holds other projects): persistent, but a
  folder-source plugin installed from there leaves a `dir:` source entry and
  a symlink under `~/.local/share/pi/pis/<pi-name>/plugin-sources/` that only
  make sense as long as the mount exists.
- npm/git sources need no attention: Roam fetches them into the (mounted)
  data dir.

Unsuitable: anywhere else under the container's `/home/pi` (no mount) – the
folder is lost on every reset, and the plugin-sources symlinks then dangle.

When copying a plugin folder into a persistent location, take `node_modules/`
along: the container has no persistent npm cache, and without it every reset
would need a fresh `npm install` there.

## Rejected Paths / Alternatives

- `bindMounts` entry for a dedicated plugins directory: works, but re-invents
  what the owner plugin folders already are.
- Pi-own folder (`~/.config/pi/server/<pi-name>/plugins/`) over the family
  folder: family is the more future-proof pick with one instance anyway.

## GIT

The first initial commit message is just a plain `initial commit`.
