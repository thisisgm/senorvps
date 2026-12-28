# Not nixpkgs' 0.41.1: it reports success when it leaves a date field empty. This is the maker's own static program.
{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
  file,
}:
let
  archFile = if stdenvNoCC.hostPlatform.isAarch64 then file.aarch64 else file;
in
stdenvNoCC.mkDerivation {
  pname = "agent-browser";
  inherit (file) version;
  src = fetchurl {
    url = file.npm_url;
    hash = file.npm_hash;
  };
  program = fetchurl { inherit (archFile) url sha256; };
  strictDeps = true;
  dontStrip = true;
  dontPatchELF = true;
  installPhase = ''
    runHook preInstall
    install -Dm755 $program $out/bin/agent-browser
    cp -r skills skill-data $out/
    runHook postInstall
  '';
  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  meta = {
    description = "Browser automation CLI for AI agents";
    homepage = "https://agent-browser.dev";
    license = lib.licenses.asl20;
    mainProgram = "agent-browser";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
