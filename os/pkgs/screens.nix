# Private screens for agents. The code is t3OS's (MIT, T3 Tools Inc.), pinned and adapted: Nix paths, no main screen, no `tailscale serve`.
{ pkgs }:
let
  libs = {
    openssl = "${pkgs.openssl.out}/lib/libcrypto.so.3";
    x11 = "${pkgs.libx11}/lib/libX11.so.6";
  };
  tools = with pkgs; [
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
  src = pkgs.fetchFromGitHub {
    owner = "pingdotgg";
    repo = "t3os";
    rev = "d40d76f0d684dceb67251a382da00bfffab57d78";
    hash = "sha256-El1laCPeM/zb/mRCl8u6VGnePlAKT37nmf4VoFaNzf0=";
  };
in
pkgs.runCommand "agent-screens"
  {
    nativeBuildInputs = [
      pkgs.makeWrapper
      pkgs.python3
    ];
  }
  ''
    d=$out/share/agent-screens; mkdir -p $out/bin $d; cp ${src}/LICENSE $d/
    python3 ${./screens-patch.py} ${src} $d ${libs.openssl} ${libs.x11}
    install -m755 $d/google-chrome $out/bin/; patchShebangs $out/bin
    makeWrapper ${pkgs.python3}/bin/python3 $out/bin/agent-screen --add-flags "$d/space.py" --prefix PATH : ${pkgs.lib.makeBinPath tools}
    makeWrapper ${pkgs.python3}/bin/python3 $out/bin/agent-screen-mcp --add-flags "$d/desktop_mcp.py" --prefix PATH : ${pkgs.lib.makeBinPath tools}''
