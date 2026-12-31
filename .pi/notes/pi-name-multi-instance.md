- date: 2026-12-31
- context: Question whether `~/.config/pi/server/<pi-name>/plugins/` collides when a second instance of the container starts. `<pi-name>` is the Pi Roam Pi name (`pi-roam --pi <name>`), defaulting to the literal name `default` — not derived from hostname or container. Each container always runs the default Pi, so two instances only collide when they share the mounted host dirs *and* the Pi name.

## Decision: optional `piName` per instance

`services.pi.instances.<name>.piName` (nullOr str, default null) is passed to
the server as `pi-roam server --pi <name>`.

- Pi Roam partitions its files under the config/data dirs by Pi name
  (`~/.config/pi/server/<name>`, `~/.local/share/pi/pis/<name>` incl.
  `server.sock`), so one host user may run several Pis over the same mounted
  dirs as long as the names differ.
- The per-user CLI dirs (`~/.pi`, `~/.agents`) are not partitioned by Pi name;
  sharing them between instances of one user is fine (like two shells).
- New assertion: two instances must not resolve the same host path for a Pi
  Roam dir (config/data) *and* run the same effective Pi name (null counts as
  `default`). Path-based alone would be wrong (same user is allowed to share
  the host dirs), name-only alone would miss explicit `piDirs` overlaps.

Rejected: deriving the Pi name from the instance name automatically — keeps a
hidden coupling between the nix instance name and Pi Roam state on the host;
explicit opt-in avoids surprises for existing configurations.