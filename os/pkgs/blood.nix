# Blood's tools under their usual names, only for the agent's shells. System services and Nix builds keep the standard ones.
# A tool is on this list only if its output matched on real agent commands and it was faster. Not on it, tested on 0.0.25:
# awk differs silently, `sed q` swallows the rest of its input, and rg is no faster than ripgrep.
{
  pkgs,
  names ? {
    jq = "bjq";
    fd = "bfd";
    sort = "bsort";
    diff = "bdiff";
    wc = "bwc";
  },
}:
let
  inherit (pkgs) lib;
  version = "0.0.25";
  compiler = pkgs.stdenv.mkDerivation {
    pname = "blood-compiler";
    inherit version;
    src = pkgs.fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
      hash = "sha256-DF6Qh37aKhdFANvgLzezWwxedxp+YJGbPrQstRf9foQ=";
    };
    sourceRoot = ".";
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    dontStrip = true;
    installPhase = "mkdir -p $out/libexec; cp -r . $out/libexec/; mkdir $out/bin; ln -s $out/libexec/blood $out/bin/blood";
  };
in
pkgs.clangStdenv.mkDerivation {
  pname = "blood-tools";
  inherit version;
  src = pkgs.fetchFromGitHub {
    owner = "anomalyco";
    repo = "blood";
    rev = "v${version}";
    hash = "sha256-2u4qny62ikTgKrgdQzO0ZXVj7nXwHL4GJCtEB6c1bFE=";
  };
  nativeBuildInputs = [
    compiler
    pkgs.lld
  ];
  # generic: rented servers often hide AVX2 from the virtual machine
  buildPhase = ''
    export HOME=$TMPDIR BLOOD_CPU=''${BLOOD_CPU:-generic} BLOOD_CC=$(type -P clang)
    ${lib.concatStrings (
      lib.mapAttrsToList (_: b: "blood build ${b}.main --release -o ${b}\n") names
    )}'';
  installPhase =
    "mkdir -p $out/bin\n"
    + lib.concatStrings (lib.mapAttrsToList (n: b: "install -m755 ${b} $out/bin/${n}\n") names)
    + ''
      mkdir $out/libexec; mv $out/bin/jq $out/libexec/jq
      clang -O2 -DBLOOD_JQ="\"$out/libexec/jq\"" -DUSUAL_JQ='"${pkgs.jq}/bin/jq"' ${./jq-guard.c} -o $out/bin/jq'';
}
