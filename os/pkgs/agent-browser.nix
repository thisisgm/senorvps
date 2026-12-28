# Not nixpkgs' 0.41.1: it reports success when it leaves a date field empty. This is the maker's own static program.
{
  stdenv,
  lib,
  fetchurl,
  versionCheckHook,
}:
let
  version = "0.45.1";
in
stdenv.mkDerivation {
  pname = "agent-browser";
  inherit version;
  src = fetchurl {
    url = "https://registry.npmjs.org/agent-browser/-/agent-browser-${version}.tgz";
    hash = "sha512-Uqhols+f/lDzeUCIfbqlAFuDg2i0BoPRLruFN+hoXJVsGENUVfB77Cgs0MI5WgtqIw3Jp+dWFqsgsI+MyaM/6Q==";
  };
  program = fetchurl {
    url = "https://github.com/vercel-labs/agent-browser/releases/download/v${version}/agent-browser-linux-musl-x64";
    hash = "sha256-NMNeMJKSasCV3DahdymARjodEAEtKpNpm8JThpsBOlU=";
  };
  dontStrip = true;
  dontPatchELF = true;
  installPhase = "install -Dm755 $program $out/bin/agent-browser; cp -r skills skill-data $out/";
  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  meta = {
    mainProgram = "agent-browser";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
