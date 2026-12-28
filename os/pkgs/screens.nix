# Private screens for agents. The code is t3OS's (MIT, T3 Tools Inc.), pinned and adapted: Nix paths, no main screen, no `tailscale serve`.
{
  lib,
  runCommand,
  fetchFromGitHub,
  makeBinaryWrapper,
  python3,
  openssl,
  libx11,
  tigervnc,
  openbox,
  xdotool,
  xprop,
  xwininfo,
  xdpyinfo,
  xset,
  imagemagick,
  xterm,
  coreutils,
  systemd,
}:
let
  libs = {
    openssl = "${openssl.out}/lib/libcrypto.so.3";
    x11 = "${libx11}/lib/libX11.so.6";
  };
  tools = [
    tigervnc
    openbox
    xdotool
    xprop
    xwininfo
    xdpyinfo
    xset
    imagemagick
    xterm
    coreutils
    systemd
  ];
  src = fetchFromGitHub {
    owner = "pingdotgg";
    repo = "t3os";
    rev = "d40d76f0d684dceb67251a382da00bfffab57d78";
    hash = "sha256-El1laCPeM/zb/mRCl8u6VGnePlAKT37nmf4VoFaNzf0=";
  };
in
runCommand "agent-screens"
  {
    nativeBuildInputs = [
      makeBinaryWrapper
      python3
    ];
    meta = {
      description = "Private screens for agents";
      homepage = "https://github.com/pingdotgg/t3os";
      license = lib.licenses.mit;
      mainProgram = "agent-screen";
      platforms = [
        "x86_64-linux"
        "aarch64-linux"
      ];
    };
  }
  ''
    d=$out/share/agent-screens; mkdir -p $out/bin $d; cp ${src}/LICENSE $d/
    python3 ${./screens-patch.py} ${src} $d ${libs.openssl} ${libs.x11}
    install -m755 $d/google-chrome $out/bin/; patchShebangs $out/bin
    makeBinaryWrapper ${python3}/bin/python3 $out/bin/agent-screen --add-flags "$d/space.py" --prefix PATH : ${lib.makeBinPath tools}
    makeBinaryWrapper ${python3}/bin/python3 $out/bin/agent-screen-mcp --add-flags "$d/desktop_mcp.py" --prefix PATH : ${lib.makeBinPath tools}''
