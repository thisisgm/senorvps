# Our own packages, all below `pkgs.vps`. They never replace a package of nixpkgs: that would rebuild everything that uses it.
pkgs:
let
  inherit (pkgs) lib callPackage;
  newest = lib.importJSON ./newest.json;
  bunFile = if pkgs.stdenv.hostPlatform.isAarch64 then newest.bun.aarch64 else newest.bun;
  # An official program, copied as its maker built it
  programs = lib.mapAttrs (name: file: callPackage ./newest.nix { inherit name file; }) (
    removeAttrs newest [
      "bun"
      "git"
      "agent-browser"
      "blood"
    ]
  );
  # The same glibc with its gconv cache built, only for the agent's shell and text tools.
  # The new store hash has the same name, and every old path inside the copy is moved to the new
  # path so replaceDependencies can rewrite only the four packages that use it.
  glibcWithGconvCache =
    pkgs.runCommandLocal pkgs.glibc.name
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        cp -a ${pkgs.glibc}/. "$out/"
        chmod -R u+w "$out"
        old=${lib.escapeShellArg "${pkgs.glibc}"}
        ${pkgs.python3}/bin/python3 - "$old" "$out" <<'PY'
        import os
        import sys

        old = os.fsencode(sys.argv[1])
        new = os.fsencode(sys.argv[2])
        out = sys.argv[2]
        if len(old) != len(new):
            raise SystemExit(f"glibc copy path length differs: {len(old)} != {len(new)}")

        for root, dirs, files in os.walk(out):
            for name in dirs + files:
                path = os.path.join(root, name)
                if os.path.islink(path):
                    target = os.fsencode(os.readlink(path))
                    if old in target:
                        os.unlink(path)
                        os.symlink(os.fsdecode(target.replace(old, new)), path)
                    continue
                if name not in files:
                    continue
                with open(path, "rb") as f:
                    data = f.read()
                if old in data:
                    with open(path, "wb") as f:
                        f.write(data.replace(old, new))

        leftover = []
        for root, dirs, files in os.walk(out):
            for name in dirs + files:
                path = os.path.join(root, name)
                if os.path.islink(path):
                    if old in os.fsencode(os.readlink(path)):
                        leftover.append(path)
                elif name in files:
                    with open(path, "rb") as f:
                        if old in f.read():
                            leftover.append(path)
        if leftover:
            raise SystemExit("references to old glibc remain: " + ", ".join(leftover[:5]))
        PY
        ${pkgs.glibc.bin}/bin/iconvconfig --output="$out/lib/gconv/gconv-modules.cache" "$out/lib/gconv"
        test -s "$out/lib/gconv/gconv-modules.cache"
        if ${pkgs.gnugrep}/bin/grep -aF -q -- "$old" "$out/lib/gconv/gconv-modules.cache"; then
          echo "glibcWithGconvCache: cache still references the old glibc path" >&2
          exit 1
        fi
      '';
  replaceAgentGlibc =
    drv:
    pkgs.replaceDependencies {
      inherit drv;
      replacements = [
        {
          oldDependency = pkgs.glibc;
          newDependency = glibcWithGconvCache;
        }
      ];
    };
  # Only bash, sed, grep and awk get the cached gconv copy. The rest of the system keeps the ordinary glibc.
  fastAgentCore = map replaceAgentGlibc [
    pkgs.bashInteractive
    pkgs.gnused
    pkgs.gnugrep
    pkgs.gawk
  ];
  execShim =
    {
      name,
      defines,
      links ? [ ],
    }:
    pkgs.pkgsStatic.stdenv.mkDerivation {
      pname = "exec-shim-${name}";
      version = "1";
      dontUnpack = true;
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        $CC -O2 -static -Wall -Wextra -Werror \
          ${lib.concatStringsSep " " (map lib.escapeShellArg defines)} \
          ${./exec-shim.c} -o $out/bin/${name}
        chmod 755 $out/bin/${name}
        ${lib.concatStringsSep "\n" (map (link: "ln -s ${name} $out/bin/${link}") links)}
        runHook postInstall
      '';
      meta = {
        mainProgram = name;
      };
    };
  homeShim =
    name: fallback:
    execShim {
      inherit name;
      defines = [
        "-DSHIM_HOME=1"
        "-DSHIM_NAME=${builtins.toJSON name}"
        "-DSHIM_FALLBACK=${builtins.toJSON fallback}"
      ];
    };
  podmanFront =
    podmanPackage:
    execShim {
      name = "podman";
      links = [ "docker" ];
      defines = [
        "-DSHIM_PODMAN=1"
        "-DSHIM_PODMAN_BIN=${builtins.toJSON "${podmanPackage}/bin/podman"}"
      ];
    };
  # Agents invoke this compiled front instead of Nixpkgs' Bash cc and ld wrappers.
  # It falls back to the official wrappers whenever Nix build variables or special flags are present.
  ccFront =
    gccPkg:
    let
      rawBinutils = gccPkg.bintools.bintools;
      glibc = pkgs.glibc;
      glibcDev = lib.getDev glibc;
      gccLib = gccPkg.cc.lib;
      dynamicLinker =
        if pkgs.stdenv.hostPlatform.isx86_64 then
          "/lib64/ld-linux-x86-64.so.2"
        else if pkgs.stdenv.hostPlatform.isAarch64 then
          "/lib/ld-linux-aarch64.so.1"
        else
          throw "ccFront: unsupported platform ${pkgs.stdenv.hostPlatform.system}";
      loader =
        if pkgs.stdenv.hostPlatform.isx86_64 then
          "${glibc}/lib/ld-linux-x86-64.so.2"
        else
          "${glibc}/lib/ld-linux-aarch64.so.1";
      macro = key: value: "-D${key}=${builtins.toJSON value}";
      defines = [
        (macro "WRAPPER_DIR" "${gccPkg}/bin")
        (macro "BINUTILS_WRAPPER_DIR" "${gccPkg.bintools}/bin")
        (macro "RAW_GCC" "${gccPkg.cc}/bin/gcc")
        (macro "RAW_GXX" "${gccPkg.cc}/bin/g++")
        (macro "RAW_LD" "${rawBinutils}/bin/ld")
        (macro "RAW_BINUTILS_BIN" "${rawBinutils}/bin")
        (macro "GLIBC_LIB" "${glibc}/lib")
        (macro "GLIBC_INCLUDE" "${glibcDev}/include")
        (macro "GCC_LIB" "${gccLib}/lib")
        (macro "DYNAMIC_LINKER" dynamicLinker)
        (macro "EXPECTED_LDFLAGS" "--dynamic-linker=${dynamicLinker}")
      ];
    in
    pkgs.pkgsStatic.stdenv.mkDerivation {
      pname = "cc-front";
      version = gccPkg.version;
      dontUnpack = true;
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        $CC -O2 -static -Wall -Wextra -Werror \
          ${lib.concatStringsSep " " (map lib.escapeShellArg defines)} \
          ${./cc-front.c} -o $out/bin/cc-front
        chmod 755 $out/bin/cc-front
        for n in gcc cc g++ c++ ld ld.bfd; do ln -s cc-front "$out/bin/$n"; done
        runHook postInstall
      '';
      doInstallCheck = true;
      installCheckPhase = ''
        runHook preInstallCheck
        tmp=$(mktemp -d)
        trap 'rm -rf -- "$tmp"' EXIT
        run_clean() { env -i HOME="$tmp" TMPDIR="$tmp" PATH="${pkgs.coreutils}/bin" "$@"; }
        printf '%s\n' '#include <stdio.h>' 'int main(void) { puts("hello"); return 0; }' > "$tmp/hello.c"
        printf '%s\n' \
          '#include <iostream>' \
          '#include <vector>' \
          'int main() {' \
          '  std::vector<int> v{1, 2, 3};' \
          '  std::cout << v.size() << std::endl;' \
          '  return 0;' \
          '}' > "$tmp/hello.cc"
        printf '%s\n' 'int answer(void) { return 42; }' > "$tmp/libanswer.c"
        run_clean "$out/bin/gcc" -O2 "$tmp/hello.c" -o "$tmp/hello"
        run_clean "$out/bin/g++" -O2 "$tmp/hello.cc" -o "$tmp/hello++"
        run_clean "$out/bin/cc" --version >/dev/null
        run_clean "$out/bin/c++" --version >/dev/null
        run_clean "$out/bin/gcc" --version >/dev/null
        run_clean "$out/bin/ld" --version >/dev/null
        run_clean "$out/bin/ld" -v >/dev/null
        run_clean "$out/bin/ld" -V >/dev/null
        run_clean "$out/bin/gcc" -shared -fPIC "$tmp/libanswer.c" -o "$tmp/libanswer.so"
        printf '%s\n' '#define ANSWER 42' > "$tmp/answer.h"
        run_clean "$out/bin/gcc" "$tmp/answer.h"
        test -s "$tmp/answer.h.gch"
        rm "$tmp/answer.h.gch"
        run_clean "$out/bin/g++" -O2 "$tmp/answer.h"
        test -s "$tmp/answer.h.gch"

        run_clean "$out/bin/gcc" -fPIC -c "$tmp/hello.c" -o "$tmp/hello.o"
        run_clean "$out/bin/gcc" -Xlinker "$tmp/hello.o" -o "$tmp/gcc-xlinker"
        ${rawBinutils}/bin/readelf -l "$tmp/gcc-xlinker" | ${pkgs.gnugrep}/bin/grep -Fq "Requesting program interpreter: ${dynamicLinker}]"
        run_clean "$out/bin/gcc" -### -Xlinker "$tmp/hello.o" 2> "$tmp/gcc-xlinker.log"
        ${pkgs.gnugrep}/bin/grep -Fq -- "--dynamic-linker=${dynamicLinker}" "$tmp/gcc-xlinker.log"
        run_clean "$out/bin/gcc" -### --static "$tmp/hello.o" 2> "$tmp/gcc-static.log"
        ${pkgs.gnugrep}/bin/grep -Fq -- '-static' "$tmp/gcc-static.log"
        if ${pkgs.gnugrep}/bin/grep -Fq -- "--dynamic-linker=${dynamicLinker}" "$tmp/gcc-static.log"; then
          echo "cc-front: --static bypassed the compiler wrapper" >&2
          exit 1
        fi
        for flag in -v -V; do
          run_clean "$out/bin/ld" "$flag" "$tmp/hello.o" -lc -e main -o "$tmp/ld-hello"
          ${rawBinutils}/bin/readelf -l "$tmp/ld-hello" | ${pkgs.gnugrep}/bin/grep -Fq "${dynamicLinker}"
        done
        run_clean "$out/bin/ld" -shared "$tmp/hello.o" -lc -o "$tmp/ld-hello.so"
        run_clean "$out/bin/ld" --dynamic-linker /custom-loader "$tmp/hello.o" -lc -e main -o "$tmp/ld-custom"
        ${rawBinutils}/bin/readelf -l "$tmp/ld-custom" | ${pkgs.gnugrep}/bin/grep -Fq 'Requesting program interpreter: /custom-loader]'
        run_clean "$out/bin/gcc" -Xlinker -I -Xlinker /custom-loader "$tmp/hello.o" -o "$tmp/gcc-custom"
        ${rawBinutils}/bin/readelf -l "$tmp/gcc-custom" | ${pkgs.gnugrep}/bin/grep -Fq 'Requesting program interpreter: /custom-loader]'
        run_clean "$out/bin/ld" --no-dynamic-linker "$tmp/hello.o" -lc -e main -o "$tmp/ld-no-interp"
        run_clean "$out/bin/gcc" -Wl,--no-dynamic-linker "$tmp/hello.o" -o "$tmp/gcc-no-interp"
        for f in "$tmp/ld-no-interp" "$tmp/gcc-no-interp"; do
          if ${rawBinutils}/bin/readelf -l "$f" | ${pkgs.gnugrep}/bin/grep -Fq INTERP; then
            echo "cc-front: unexpected interpreter in $f" >&2
            exit 1
          fi
        done
        ${rawBinutils}/bin/readelf -l "$tmp/hello" | ${pkgs.gnugrep}/bin/grep -Fq "${dynamicLinker}"
        ${rawBinutils}/bin/readelf -l "$tmp/hello++" | ${pkgs.gnugrep}/bin/grep -Fq "${dynamicLinker}"
        ${rawBinutils}/bin/readelf -d "$out/bin/cc-front" | ${pkgs.gnugrep}/bin/grep -Fq "no dynamic section"
        for f in "$tmp/hello" "$tmp/hello++" "$tmp/libanswer.so"; do
          if ${rawBinutils}/bin/readelf -d "$f" | ${pkgs.gnugrep}/bin/grep -E 'R(UN)?PATH' | ${pkgs.gnugrep}/bin/grep -Fq /nix/store; then
            echo "cc-front: unexpected Nix store RPATH in $f" >&2
            exit 1
          fi
        done
        run_clean "${loader}" --library-path "${glibc}/lib:${gccLib}/lib" "$tmp/hello" | ${pkgs.gnugrep}/bin/grep -qx hello
        run_clean "${loader}" --library-path "${glibc}/lib:${gccLib}/lib" "$tmp/hello++" | ${pkgs.gnugrep}/bin/grep -qx 3
        runHook postInstallCheck
      '';
      meta = {
        description = "Compiled agent front for gcc, g++ and ld";
        mainProgram = "gcc";
        platforms = [
          "x86_64-linux"
          "aarch64-linux"
        ];
      };
    };
in
programs
// {
  inherit
    glibcWithGconvCache
    fastAgentCore
    homeShim
    podmanFront
    ccFront
    ;
  blood = callPackage ./blood.nix { file = newest.blood; };
  screens = callPackage ./screens.nix { };
  agent-browser = callPackage ./agent-browser.nix { file = newest.agent-browser; };
  senormcp = callPackage ./senormcp.nix { };
  # These need more than a copied program, so they are the Nix packages with the newest version put in
  bun = pkgs.bun.overrideAttrs {
    inherit (newest.bun) version;
    src = pkgs.fetchurl { inherit (bunFile) url sha256; };
  };
  git = pkgs.git.overrideAttrs (
    _: _: {
      inherit (newest.git) version;
      doInstallCheck = false;
      src = pkgs.fetchurl {
        inherit (newest.git) url sha256;
      };
    }
  );
  # Nixpkgs builds GCC without profile data, so compiling took 40% longer than on Ubuntu. This is its own switch for the tuned build.
  # Only the agent's compiler: packages keep the usual one, and servers get this one ready made with the release.
  gcc = pkgs.wrapNonDeterministicGcc pkgs.stdenv pkgs.gcc;
  # Only for agents, because parts of Nix expect Bash behind /bin/sh. `sh` is dash, as on Ubuntu: it starts in less than half the time of Bash, and scripts behave as their writers tested them
  sh =
    pkgs.runCommandLocal "sh-dash"
      {
        meta.priority = -10;
      }
      "mkdir -p $out/bin; ln -s ${lib.getExe pkgs.dash} $out/bin/sh; ln -s ${lib.getExe pkgs.dash} $out/bin/dash";
  # The usual coreutils load OpenSSL at each start, which costs 1.4 ms per command. Only the checksum programs are faster with it.
  coreutils =
    pkgs.runCommandLocal "coreutils-quick"
      {
        meta.priority = -10;
      }
      "mkdir -p $out/bin; for f in ${pkgs.coreutils}/bin/*; do case $f in *sum) ;; *) ln -s $f $out/bin/ ;; esac; done";
}
