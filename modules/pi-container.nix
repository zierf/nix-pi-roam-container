# NixOS module: run the Pi coding agent CLI and the Pi Roam server in a native
# systemd-nspawn container, one container per user instance.
#
# `services.pi.instances.<name>` generates a `containers."pi-<name>"` nspawn
# container. Each container runs the Pi Roam server as a systemd service and
# exposes its web UI on the host via `forwardPorts` (default port 8799). The
# container is isolated (`privateNetwork`) and ephemeral, but the Pi/Roam
# config + data directories are bind-mounted from the host so they survive
# container resets and can be reused for an unsandboxed host Pi later.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.services.pi;

  # Pi CLI + Pi Roam packages, taken from this flake's package exports so the
  # container always runs the same pinned release as `packages.<system>`.
  # `inputs` is provided by the consuming flake's specialArgs.
  piSystem = pkgs.stdenv.hostPlatform.system;
  piCli = inputs.pi.packages.${piSystem}.pi;
  piRoam = inputs.pi.packages.${piSystem}.pi-roam;

  # Instance names. Nix attribute sets are sorted by name, so this order is
  # deterministic (a literal "source order" is not expressible in Nix).
  instanceNames = lib.attrNames cfg.instances;

  # Whether any instance is configured. Host-side side effects (NAT, IP
  # forwarding, tmpfiles, the activation snippet) are only applied when there
  # is at least one instance, so hosts without Pi instances are untouched.
  hasInstances = cfg.instances != { };

  # Auto address allocation from `services.pi.addressBase`: instance i (0-based
  # in attrNames order) gets host `<base>.<2i+1>` and local `<base>.<2i+2>`.
  # With `localAddress` set, nspawn configures /32 + point-to-point routing, so
  # no real /24 semantics are required — only unique addresses. Per-instance
  # `hostAddress`/`localAddress` override the auto values.
  instanceAddresses = lib.listToAttrs (
    lib.imap0 (
      i: name:
      let
        inst = cfg.instances.${name};
      in
      lib.nameValuePair name {
        host =
          if inst.hostAddress != null then inst.hostAddress else "${cfg.addressBase}.${toString (2 * i + 1)}";
        local =
          if inst.localAddress != null then
            inst.localAddress
          else
            "${cfg.addressBase}.${toString (2 * i + 2)}";
      }
    ) instanceNames
  );

  # Fixed Pi directory semantics (plan §4.4). Container-side paths are fixed
  # under /home/pi (where Pi/Roam look for them); host-side defaults come from
  # the instance user's home. Read-only/read-write is fixed per directory.
  piDirSpecs = [
    {
      key = "agent";
      suffix = ".pi";
      containerPath = "/home/pi/.pi";
      readOnly = false; # CLI: settings, models.json, mcp, sessions, extensions
    }
    {
      key = "config";
      suffix = ".config/pi";
      containerPath = "/home/pi/.config/pi";
      readOnly = false; # Roam writes plugins/ and server config state here
    }
    {
      key = "data";
      suffix = ".local/share/pi";
      containerPath = "/home/pi/.local/share/pi";
      readOnly = false; # Roam: stores, sign-ins, sockets
    }
    {
      key = "state";
      suffix = ".local/state/pi";
      containerPath = "/home/pi/.local/state/pi";
      readOnly = false; # Roam: logs
    }
    {
      key = "cache";
      suffix = ".cache/pi";
      containerPath = "/home/pi/.cache/pi";
      readOnly = false; # Roam: node compile cache (regenerable)
    }
    {
      key = "skills";
      # Mount ~/.agents itself, not ~/.agents/skills: systemd-tmpfiles creates
      # missing intermediate directories root-owned and then refuses the
      # ownership transition ("unsafe path transition" during canonicalization,
      # exit 73), so a nested target would fail activation on a host without
      # ~/.agents. A target directly under $HOME is created with the rule's
      # ownership. Pi reads its user/global skills from ~/.agents/skills.
      suffix = ".agents";
      containerPath = "/home/pi/.agents";
      readOnly = false; # CLI: user/global skills directory
    }
  ];

  # The Pi name an instance runs: `piName` when set, else the default Pi,
  # which Pi Roam names `default`. Pi Roam keeps each Pi's own files under a
  # subdirectory named after the Pi (`~/.config/pi/server/<name>`,
  # `~/.local/share/pi/pis/<name>`, …), so two instances of one user may
  # share the mounted host dirs as long as their Pi names differ.
  effectivePiName = inst: if inst.piName != null then inst.piName else "default";

  # Effective host path for one Pi directory. `piDirs` is an attrsOf, so an
  # absent key (the default) falls back to the user's standard path under their
  # home, while an explicitly-set key wins: a string mounts that host path and
  # an explicit null skips the directory entirely.
  piDirHostPath =
    inst: spec:
    let
      home = config.users.users.${inst.user}.home or "/home/${inst.user}";
    in
    if lib.hasAttr spec.key inst.piDirs then inst.piDirs.${spec.key} else "${home}/${spec.suffix}";
  # All bind mounts for one instance, as an attrset keyed by container path
  # (the shape `containers.<name>.bindMounts` expects). Combines the fixed
  # piDirs mounts with the explicit bindMounts list (entries with hostPath
  # null are skipped). Explicit mounts win on a container-path collision, but
  # an assertion below rejects such collisions.
  instanceBindMounts =
    inst:
    let
      piDirMounts = lib.listToAttrs (
        lib.filter (m: m.value.hostPath != null) (
          lib.map (
            spec:
            lib.nameValuePair spec.containerPath {
              hostPath = piDirHostPath inst spec;
              isReadOnly = spec.readOnly;
            }
          ) piDirSpecs
        )
      );
      explicitMounts = lib.listToAttrs (
        lib.map (
          m:
          lib.nameValuePair m.containerPath {
            hostPath = m.hostPath;
            isReadOnly = m.readOnly;
          }
        ) (lib.filter (m: m.hostPath != null) inst.bindMounts)
      );
    in
    piDirMounts // explicitMounts;

  # Host-side tmpfiles rules: pre-create every mounted host directory with the
  # instance user's ownership before nspawn starts — `--bind=` refuses a
  # missing source. `nixos-rebuild switch` does not run
  # systemd-tmpfiles-setup, so an activation snippet below applies these.
  hostTmpfilesRules = lib.flatten (
    lib.mapAttrsToList (
      _name: inst:
      let
        user = inst.user;
        group = config.users.users.${user}.group or "users";
        mounts = instanceBindMounts inst;
      in
      lib.mapAttrsToList (_containerPath: m: "d ${m.hostPath} 0755 ${user} ${group} -") mounts
    ) cfg.instances
  );

  # Store file with the host tmpfiles rules. The activation snippet below runs
  # `systemd-tmpfiles --create` on it so `nixos-rebuild switch` (which does not
  # run systemd-tmpfiles-setup) still creates the bind sources before the first
  # container start.
  hostTmpfilesFile = pkgs.writeText "pi-tmpfiles.conf" (lib.concatStringsSep "\n" hostTmpfilesRules);

  # Container-side tmpfiles rules: /home/pi plus the parent directories of the
  # bind targets, owned by the pi user. systemd-nspawn creates missing bind
  # targets and their parents itself (nspawn-mount.c mkdir_parents + mkdir),
  # but as root/0755; Roam's privacy checks require the data/state/cache
  # parents to be user- or root-owned and not world-writable, so we pin the
  # ownership here. These rules run at container activation, before the Roam
  # service starts.
  containerTmpfilesRules =
    inst:
    let
      user = "pi";
      group = config.users.users.${inst.user}.group or "users";
      mounts = instanceBindMounts inst;
      # Parent directory of each bind target, deduplicated. /home/pi itself is
      # covered by the explicit home rule, so it is excluded here (otherwise
      # it would be emitted twice with conflicting modes).
      parents = lib.unique (
        lib.filter (p: p != "/" && p != "/home/pi") (
          map (containerPath: lib.dirOf containerPath) (builtins.attrNames mounts)
        )
      );
    in
    [ "d /home/pi 0700 ${user} ${group} -" ] ++ map (p: "d ${p} 0755 ${user} ${group} -") parents;

  # Generate one nspawn container per instance.
  mkPiContainer =
    name: inst:
    let
      addrs = instanceAddresses.${name};
      hostUser = config.users.users.${inst.user};
      hostGroup = hostUser.group;
      hostGroupGid = config.users.groups.${hostGroup}.gid;
      mounts = instanceBindMounts inst;

      # Roam only accepts non-local requests whose Host header matches an
      # allowed --public-host name. When publicHost is set, listen on all
      # interfaces and advertise that name/IP; otherwise stay loopback-only
      # (UI reachable only from inside the container).
      roamListenArgs =
        if inst.publicHost != null then
          "--host 0.0.0.0 --public-host ${lib.escapeShellArg inst.publicHost}"
        else
          "";

      # `--pi <name>` names the Pi the server runs; without it the server
      # runs the default Pi (`default`). Set piName to run more than one Pi
      # over the same mounted host dirs (same user) without collision.
      roamPiArgs = if inst.piName != null then "--pi ${lib.escapeShellArg inst.piName}" else "";
    in
    lib.nameValuePair "pi-${name}" {
      privateNetwork = true;
      hostAddress = addrs.host;
      localAddress = addrs.local;
      # DNAT the host port to the container's Roam, unless `forwardPort` is
      # off (a host-side reverse proxy owns the port then).
      forwardPorts =
        if inst.forwardPort then
          [
            {
              protocol = "tcp";
              hostPort = inst.port;
              containerPort = 8799; # Pi Roam's default server port
            }
          ]
        else
          [ ];
      ephemeral = inst.ephemeral;
      autoStart = inst.autoStart;
      bindMounts = mounts;

      config = {
        # Mirror the host instance user's identity so bind-mounted files keep
        # their ownership (nspawn privateUsers defaults to "no" → no remap).
        users.groups.${hostGroup} = {
          gid = hostGroupGid;
        };
        users.users.pi = {
          isNormalUser = true;
          uid = hostUser.uid;
          home = "/home/pi";
          group = hostGroup;
        };

        # Match the host's stateVersion so the container does not run state
        # upgrade scripts for a release it was never installed at.
        system.stateVersion = config.system.stateVersion;

        # NixOS gives every container a default-deny firewall. Left unset it
        # drops the inbound TCP that `forwardPorts` DNATs (or a host-side
        # reverse proxy connects) to Roam (the container answers ICMP but TCP
        # times out). Open the Roam server port so the host side actually
        # reaches the server.
        networking.firewall.allowedTCPPorts = [ 8799 ];

        # Pi CLI + Roam server CLI at stable paths
        # (/run/current-system/sw/bin/…). Interactive use runs as the
        # container's `pi` user, whose home holds the bind-mounted Pi dirs:
        # `machinectl shell pi@pi-<name>`; `pi-roam login` there prints a
        # fresh Roam sign-in link. `git` is included because the agent shells
        # out to it (status/diff/commits, `pi install` from git URLs) and the
        # minimal container closure has none. `extraPackages` appends the
        # instance's own picks (e.g. a pager the host git config expects).
        environment.systemPackages = [
          piCli
          piRoam
        ]
        ++ builtins.attrValues {
          inherit (pkgs)
            file
            git
            ;
        }
        ++ inst.extraPackages;

        # Pi Roam server as a systemd service, running as user pi.
        systemd.services.pi-roam = {
          description = "Pi Roam server";
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          # NixOS units get only a minimal PATH (the `path` option's
          # default: coreutils, findutils, gnugrep, gnused, systemd), and
          # the container has no FHS /bin or /usr/bin. Roam's shell
          # detection looks for /bin/bash, then `bash` on PATH, then falls
          # back to `sh` — none of which the minimal PATH provides — and
          # the agent's tools (git, grep, …) resolve by name. Put the
          # container's profile bins on the unit's PATH, like a login
          # shell gets. mkForce because the `path` option's default sets
          # the same variable at the same priority.
          environment.PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin:/run/current-system/sw/sbin";
          serviceConfig = {
            User = "pi";
            ExecStart = "${piRoam}/bin/pi-roam server --port 8799 ${roamPiArgs} ${roamListenArgs}";
            Restart = "on-failure";
          };
        };

        systemd.tmpfiles.rules = containerTmpfilesRules inst;
      };
    };

  piContainers = lib.listToAttrs (lib.mapAttrsToList mkPiContainer cfg.instances);
  # --- Assertion helpers -------------------------------------------------
  ports = map (n: cfg.instances.${n}.port) instanceNames;
  duplicatePorts = (lib.length ports) != (lib.length (lib.unique ports));

  # Pi identity collisions: two instances sharing the resolved host path of
  # a Pi Roam directory (config or data) *and* the same effective Pi name
  # would run as one Pi over the same files – the same `server/<name>`
  # config, and the same data dir with its `server.sock` – fighting over
  # both. The per-user CLI dirs (`~/.pi`, `~/.agents`) are not partitioned
  # by Pi name, but sharing them is fine: that is what two shells of one
  # user do too.
  piDirPath = inst: key: piDirHostPath inst (lib.findFirst (s: s.key == key) null piDirSpecs);
  collidingPiNames =
    let
      identities = lib.mapAttrsToList (name: inst: {
        inherit name;
        pi = effectivePiName inst;
      }) cfg.instances;
      # An identity pair per (directory, name): two equal entries mean two
      # instances run the same Pi name over the same host path.
      pairs = lib.flatten (
        map (key: lib.map ({ name, pi }: { inherit name key pi; }) identities) [
          "config"
          "data"
        ]
      );
      entry = p: "${p.key}:${piDirPath cfg.instances.${p.name} p.key}:${p.pi}";
      strings = map entry pairs;
    in
    lib.unique (lib.filter (s: (lib.length (lib.filter (x: x == s) strings)) > 1) strings);
  duplicatePiNames = collidingPiNames != [ ];

  piDirContainerPaths = map (s: s.containerPath) piDirSpecs;

  # Per instance: explicit bindMount containerPaths must be unique among
  # themselves and must not collide with the fixed Pi directory container
  # paths (an explicit mount would otherwise silently shadow a Pi dir mount).
  instanceMountCollisions = lib.filterAttrs (
    _name: inst:
    let
      explicitPaths = map (m: m.containerPath) inst.bindMounts;
      hasDuplicates = (lib.length explicitPaths) != (lib.length (lib.unique explicitPaths));
      collidesWithPiDirs = lib.any (p: lib.elem p piDirContainerPaths) explicitPaths;
    in
    hasDuplicates || collidesWithPiDirs
  ) cfg.instances;

  # --- Options -----------------------------------------------------------
  instanceModule = lib.types.submodule (
    { ... }:
    {
      options = {
        user = lib.mkOption {
          type = lib.types.str;
          description = ''
            Name of the host user whose identity this instance uses. The
            container's `pi` user gets this user's UID and primary group, and
            the Pi directory defaults are derived from this user's home.
          '';
        };

        piName = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Name of the Pi this instance runs, passed to the server as
            `pi-roam server --pi <name>`. null (the default) runs the default
            Pi, which Pi Roam names `default`. Pi Roam keeps each Pi's files
            under a subdirectory of the config/data directories named after
            the Pi (`~/.config/pi/server/<name>`,
            `~/.local/share/pi/pis/<name>`, …), so instances sharing a host
            user (and thus the same mounted Pi dirs) need distinct `piName`s;
            instances over different host paths do not.
          '';
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 8799;
          description = ''
            Host port that is forwarded to the Pi Roam server's port 8799 in
            the container. Must be unique across all instances.
          '';
        };

        forwardPort = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether nspawn DNATs the host port to the container's Roam port
            (see `port`). Set to false when another host-side service — e.g.
            a TLS-terminating reverse proxy — owns that port instead; the
            instance's `port` then only names the UI port.
          '';
        };

        hostAddress = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Host-side veth address of this instance. null = auto-allocate from
            `services.pi.addressBase`.
          '';
        };

        localAddress = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Container-side veth address of this instance. null =
            auto-allocate from `services.pi.addressBase`.
          '';
        };

        publicHost = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Name or IP that clients use to reach the Roam UI (e.g. the host's
            LAN IP). When set, Roam listens on 0.0.0.0 and accepts requests
            whose Host header matches this value. When null, Roam stays
            loopback-only and the UI is reachable only from inside the
            container.
          '';
        };

        piDirs = lib.mkOption {
          type = lib.types.attrsOf (lib.types.nullOr lib.types.str);
          default = { };
          description = ''
            Host paths for the Pi directories. Recognized keys: `agent`,
            `config`, `data`, `state`, `cache`, `skills`.

            - An absent key uses the standard path derived from the instance
              user's home (`agent` → `~/.pi`, `config` → `~/.config/pi`,
              `data` → `~/.local/share/pi`, `state` → `~/.local/state/pi`,
              `cache` → `~/.cache/pi`, `skills` → `~/.agents`; Pi reads its
              user/global skills from `~/.agents/skills`).
            - A key set to `null` skips that directory (not mounted).
            - A key set to a string mounts that host path instead.

            All directories are mounted read-write.
          '';
        };

        bindMounts = lib.mkOption {
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                hostPath = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  description = ''
                    Host path to mount into the container. null skips this
                    entry.
                  '';
                };
                containerPath = lib.mkOption {
                  type = lib.types.str;
                  description = "Container path to mount the host path onto.";
                };
                readOnly = lib.mkOption {
                  type = lib.types.bool;
                  default = true;
                  description = "Whether to mount the host path read-only.";
                };
              };
            }
          );
          default = [ ];
          description = ''
            Additional host directories to mount into the container. There are
            no defaults: an empty list means the container sees no host paths
            beyond the Pi directories. Entries with `hostPath = null` are
            skipped.
          '';
        };

        extraPackages = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = [ ];
          description = ''
            Additional packages for the container's environment.systemPackages.
            For tools the agent or a mounted host git config expects on PATH —
            e.g. a pager like delta — that the minimal container closure lacks.
          '';
        };

        autoStart = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether to start this container automatically at boot.";
        };

        ephemeral = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether the container runs ephemeral (its OS-tree changes are
            discarded on stop; only the bind-mounted paths persist).
          '';
        };
      };
    }
  );
in
{
  options.services.pi = {
    addressBase = lib.mkOption {
      type = lib.types.str;
      default = "192.168.200";
      description = ''
        Base IPv4 prefix for the automatically assigned container veth
        addresses. Instance i (in definition order) gets host address
        `<base>.<2i+1>` and local address `<base>.<2i+2>`. Must not collide
        with the LAN or any other routed network.
      '';
    };

    instances = lib.mkOption {
      type = lib.types.attrsOf instanceModule;
      default = { };
      description = ''
        Pi instances. Each entry generates a `pi-<name>` systemd-nspawn
        container running the Pi Roam server. One user = one instance = one
        UID.
      '';
    };
  };
  config = {
    # One nspawn container per instance.
    containers = piContainers;

    # Host-side tmpfiles: pre-create every bind-mounted host directory with the
    # instance user's ownership (nspawn --bind= refuses a missing source).
    systemd.tmpfiles.rules = hostTmpfilesRules;

    # `nixos-rebuild switch` does not run systemd-tmpfiles-setup, so apply the
    # host tmpfiles rules from an activation snippet instead; this makes the
    # first container start after a switch succeed without a reboot.
    system.activationScripts.pi-tmpfiles = lib.mkIf hasInstances {
      text = ''
        ${pkgs.systemd}/bin/systemd-tmpfiles --create ${hostTmpfilesFile}
      '';
    };

    # Outbound NAT for the containers (model-catalog refresh, `pi install`,
    # extension updates). The nspawn module sets up no NAT of its own, and
    # `networking.nat.enable` does not enable IP forwarding, so this module
    # owns both via mkDefaults (a user configuration can still override).
    # Gated on hasInstances so hosts without Pi instances are untouched.
    boot.kernel.sysctl."net.ipv4.ip_forward" = lib.mkIf hasInstances (lib.mkDefault true);
    networking.nat = lib.mkIf hasInstances {
      enable = lib.mkDefault true;
      # Host-side veth of each container. systemd-nspawn names it
      # `ve-<container name>` (see systemd-nspawn(1)); note the 15-character
      # interface-name limit, so very long instance names would be truncated +
      # hashed by nspawn and would need `--network-veth-extra` instead.
      internalInterfaces = lib.mkDefault (map (n: "ve-pi-${n}") instanceNames);
      # externalInterface is intentionally left null: MASQUERADE without an -o
      # qualifier works and avoids hard-coding the host's WAN interface.
    };

    assertions = [
      {
        assertion = !duplicatePorts;
        message = "services.pi: the `port` of every instance must be unique, but there are duplicates.";
      }
      {
        assertion = !duplicatePiNames;
        message = ''
          services.pi: two instances resolve the same host path for a Pi Roam
          directory (config/data) and run the same Pi name, so they would share
          one Pi's files (${lib.concatStringsSep ", " collidingPiNames}).
          Give one of them its own `piName`, or point their `piDirs` at
          different host paths.
        '';
      }
      {
        assertion = instanceMountCollisions == { };
        message = ''
          services.pi: within one instance the `bindMounts` containerPath must
          be unique and must not collide with the fixed Pi directory container
          paths (${lib.concatStringsSep ", " piDirContainerPaths}).
        '';
      }
    ];
  };
}
