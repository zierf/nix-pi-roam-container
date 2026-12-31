{
  lib,
  buildNpmPackage,
  fetchurl,
  nodejs_26,
  gnutar,
  gzip,
  runCommand,
}:

let
  pname = "pi-roam";
  version = "1.12.0";

  # The npm tarball ships a prebuilt dist/ but no package-lock.json. buildNpmPackage
  # requires a lockfile (npmConfigHook validates src <-> npmDeps consistency and runs
  # `npm ci` against it), so we vendor a generated one next to this file and splice it
  # into src together with the unpacked tarball.
  tarball = fetchurl {
    url = "https://registry.npmjs.org/@earendil-works/pi-roam/-/pi-roam-${version}.tgz";
    hash = "sha256-7aWfGyna5BajnbnWznU++AwWNsuHEqBeXFJM43beKkE=";
  };

  src =
    runCommand "${pname}-src-${version}"
      {
        nativeBuildInputs = [
          gnutar
          gzip
        ];
      }
      ''
        mkdir -p "$out"
        # npm tarballs nest everything under a top-level "package/" directory.
        tar xzf '${tarball}' --strip-components=1 -C "$out"
        cp ${./pi-roam-lock.json} "$out/package-lock.json"
      '';
in

buildNpmPackage (finalAttrs: {
  inherit pname version src;

  # Roam requires node >= 26.15.1 (engines); nodejs_26 provides 26.15.1.
  nodejs = nodejs_26;

  # dist/ is already built inside the tarball — skip the (not shipped) build script.
  dontNpmBuild = true;

  npmDepsHash = "sha256-Fb8yPnVUJ+yPA+RqTVfhEH1PlpX5YIRjCm2bazeE1lU=";

  meta = {
    description = "Pi Roam — web UI and server for the Pi coding agent";
    homepage = "https://github.com/earendil-works/pi";
    license = lib.licenses.mit;
    mainProgram = "pi-roam";
    platforms = nodejs_26.meta.platforms;
  };
})
