# The newest official program of one tool in newest.json, which host/newest.sh writes before each release. Nix packages are days to weeks behind.
{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  unzip,
  zlib,
  autoPatchelfHook,
  makeBinaryWrapper,
  versionCheckHook,
  writableTmpDirAsHomeHook,
  name,
  file,
}:
let
  archFile = if stdenvNoCC.hostPlatform.isAarch64 then file.aarch64 else file;
  archive =
    lib.hasSuffix ".zip" archFile.url
    || lib.hasSuffix ".tar.gz" archFile.url
    || lib.hasSuffix ".tar.xz" archFile.url;
  install = {
    mold = "cp -r mold-*/. $out/";
    uv = "install -m755 */uv */uvx $out/bin/";
    kache = "install -m755 kache kache-engine $out/bin/";
    pnpm = ''
      cp -r . $out/lib; for x in pnpm pn; do ln -s ../lib/pnpm $out/bin/$x; done
      for x in pnpx pnx; do makeBinaryWrapper $out/bin/pnpm $out/bin/$x --add-flags dlx; done'';
  };
in
stdenv.mkDerivation {
  pname = name;
  inherit (file) version;
  src = fetchurl { inherit (archFile) url sha256; };
  sourceRoot = ".";
  dontUnpack = !archive;
  dontStrip = true;
  nativeBuildInputs = [
    unzip
    autoPatchelfHook
    makeBinaryWrapper
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    zlib
  ];
  installPhase =
    "runHook preInstall; mkdir -p $out/bin\n"
    + (install.${name} or (
      if archive then
        ''install -m755 "$(find . -type f -name ${name} | head -1)" $out/bin/${name}''
      else
        "install -m755 $src $out/bin/${name}"
    )
    )
    + "\nrunHook postInstall";
  doInstallCheck = true;
  nativeInstallCheckInputs = [
    versionCheckHook
    writableTmpDirAsHomeHook
  ];
  versionCheckKeepEnvironment = [ "HOME" ];
  meta = {
    mainProgram = name;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
