# Blood's tools under their usual names, only for the agent's shells. System services and Nix builds keep the standard ones.
# A tool is on this list only if its output matched on real agent commands and it was faster. Not on it, tested on 0.0.25:
# awk differs silently, `sed q` swallows the rest of its input, and rg is no faster than ripgrep.
{
  lib,
  stdenv,
  clangStdenv,
  fetchurl,
  fetchFromGitHub,
  autoPatchelfHook,
  writableTmpDirAsHomeHook,
  lld,
  jq,
  names ? {
    jq = "bjq";
    fd = "bfd";
    sort = "bsort";
    diff = "bdiff";
    wc = "bwc";
  },
}:
let
  version = "0.0.25";
  compiler = stdenv.mkDerivation (finalAttrs: {
    pname = "blood-compiler";
    inherit version;
    src = fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
      hash = "sha256-DF6Qh37aKhdFANvgLzezWwxedxp+YJGbPrQstRf9foQ=";
    };
    sourceRoot = ".";
    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [ stdenv.cc.cc.lib ];
    strictDeps = true;
    dontStrip = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/libexec
      cp -r . $out/libexec/
      mkdir -p $out/bin
      ln -s $out/libexec/blood $out/bin/blood
      runHook postInstall
    '';
  });
in
clangStdenv.mkDerivation (finalAttrs: {
  pname = "blood-tools";
  inherit version;
  src = fetchFromGitHub {
    owner = "anomalyco";
    repo = "blood";
    tag = "v${version}";
    hash = "sha256-2u4qny62ikTgKrgdQzO0ZXVj7nXwHL4GJCtEB6c1bFE=";
  };
  nativeBuildInputs = [
    compiler
    lld
    writableTmpDirAsHomeHook
  ];
  strictDeps = true;
  # generic: rented servers often hide AVX2 from the virtual machine
  buildPhase = ''
    runHook preBuild
    export BLOOD_CPU=''${BLOOD_CPU:-generic}
    export BLOOD_CC=$(type -P clang)
    ${lib.concatStrings (lib.mapAttrsToList (_: b: "blood build ${b}.main --release -o ${b}\n") names)}
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/libexec
    ${lib.concatStrings (lib.mapAttrsToList (n: b: "install -m755 ${b} $out/bin/${n}\n") names)}
    mv $out/bin/jq $out/libexec/jq
    clang -O2 -DBLOOD_JQ="\"$out/libexec/jq\"" -DUSUAL_JQ='"${jq}/bin/jq"' ${./jq-guard.c} -o $out/bin/jq
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    echo '{"a":1}' | "$out/bin/jq" -c .a | grep -qx 1
    TZ=UTC "$out/bin/jq" -n -r '1700000000 | strflocaltime("%Y-%m-%dT%H:%M:%SZ")' | grep -qx '2023-11-14T22:13:20Z'
    "$out/bin/fd" --version >/dev/null
    printf 'b\na\n' | "$out/bin/sort" | grep -qx a
    printf 'one two\n' | "$out/bin/wc" -w | grep -Eq '^[[:space:]]*2$'
    tmp=$(mktemp -d)
    printf 'a\n' > "$tmp/a"
    printf 'a\n' > "$tmp/b"
    "$out/bin/diff" "$tmp/a" "$tmp/b"
    runHook postInstallCheck
  '';
  meta = {
    description = "Faster drop-in replacements for jq, fd, sort, diff and wc";
    homepage = "https://github.com/anomalyco/blood";
    license = lib.licenses.mit;
    mainProgram = "jq";
    platforms = [ "x86_64-linux" ];
  };
})
