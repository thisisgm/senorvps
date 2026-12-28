#!/usr/bin/env python3
"""Builds apt.tsv: Ubuntu package -> Nix packages that ship the same files.

A match is never a guess by name. Ubuntu's Contents list says what a package contains
(commands, shared libraries, pkg-config files, headers, fonts). The Nix index says which Nix package has them.
Line: ubuntu-package <tab> kind <tab> nix attributes, PyPI names or .deb file and hash <tab> files that must exist after the install <tab> dependencies of a .deb <tab> .deb file and hash to use when Nix has no ready copy
"""
import collections, gzip, os, pickle, re, sys
D = sys.argv[1]
TOP = 8                       # files kept as proof per package
LIB = re.compile(r'^(lib[\w.+-]*?\.so(?:\.\d+)?)')
BAD = re.compile(r'(^|[-_.])(unwrapped|minimal|static|musl|cross|debug|legacy|unstable|beta|nightly|git|full|slim|bootstrap|compat|old|esr|dev|headless|no-?x|nox|lts)([-_.0-9]|$)|^(pkgs|texlive|python\d+Packages|haskellPackages|perl\d*Packages|ocamlPackages|rubyPackages|nodePackages|emacsPackages|vimPlugins|gnome2|linuxKernel|linuxPackages\w*|darwin|windows|wine\w*|pkgsi686Linux|pkgsCross|pkgsMusl|pkgsStatic|busybox|toybox|uutils\w*|unixtools|llvmPackages_git)(\.|$)')

CORE = re.compile(r'libc6|libc6-(dev|i386|amd64)|libc-(bin|dev-bin)|locales(-all)?|linux-(libc-dev|image|headers|modules|generic|firmware).*|libgcc-s1|libstdc\+\+6|gcc-\d+-base|base-(files|passwd)|bash|dash|coreutils.*|login.*|passwd|util-linux|init|init-system-helpers|systemd(-.*)?|udev|libsystemd0|libpam.*|sudo(-rs)?|apt|dpkg|debconf|debianutils|perl-base|openssh-(client|server|sftp-server)|grub-.*|initramfs-tools.*|adduser|ucf|lsb-base|mount|hostname|sysvinit-utils|netbase|tzdata')

def key(path):
    """The part of a path that must match on both sides, or None."""
    b = path.rsplit('/', 1)[-1]
    if re.search(r'(^|/)(s?bin|games)/[^/]+$', path): return 'bin/' + b
    if b.endswith('.pc') and '/pkgconfig/' in path: return 'pc/' + b
    if re.search(r'(^|/)include/', path) and b.endswith(('.h', '.hpp')):
        p = path.split('include/', 1)[1]; p = re.sub(r'^x86_64-linux-gnu/', '', p); return 'h/' + p
    if re.search(r'(^|/)lib/(x86_64-linux-gnu/)?[^/]+$', path) and (m := LIB.match(b)): return 'so/' + m[1]
    if '/fonts/' in path and b.lower().endswith(('.ttf', '.otf', '.ttc')): return 'font/' + b
    return None

OK = {}   # attribute -> name in the store path, e.g. netcat -> libressl
for l in open(f'{D}/attrs.tsv'):
    a, _, outs = l.partition('\t'); m = re.search(r'/nix/store/\w{32}-(.+?)(?:-\d[^/ ]*)?(?:\s|$)', outs); OK[a] = m[1] if m else ''
nix = collections.defaultdict(set); size = collections.Counter()
for l in open(f'{D}/nix.txt', errors='replace'):
    f = l.split(None, 3)
    if len(f) < 4 or f[2] == 'd' or f[0].startswith('('): continue
    attr = f[0].rsplit('.', 1)[0]; path = f[3].strip().split('/', 4)[-1]
    k = key(path)
    if attr not in OK: continue
    if k and (attr.count('.') == 0 or attr.startswith(('xorg.', 'gst_all_1.', 'kdePackages.', 'qt6.', 'nerd-fonts.'))): nix[k].add(attr); size[attr] += k[:4] == 'bin/'

ub = collections.defaultdict(set); pypi = collections.defaultdict(set); C = f'{D}/contents2.pickle'
real = set()   # packages with more than documentation. The others only pull in their dependencies
for l in (() if os.path.exists(C) else gzip.open(f'{D}/ubu.gz', 'rt', errors='replace')):
    path, _, pk = l.rstrip().rpartition(' '); path = path.strip().split('\t')[0].strip() if '\t' in path else path.strip()
    pk = pk.split('\t')[-1]
    names = [p.rsplit('/', 1)[-1] for p in pk.split(',')]
    if not re.match(r'usr/share/(doc|doc-base|lintian|man|bug|locale)/', path): real.update(names)
    if m := re.search(r'python3/dist-packages/([\w.+-]+?)-\d[^/]*\.(?:dist|egg)-info(?:/|$)', path):
        for n in names: pypi[n].add(m[1].replace('_', '-'))
    if k := key(path):
        for n in names: ub[n].add(k)

if os.path.exists(C): ub, pypi, real = pickle.load(open(C, 'rb'))
else: pickle.dump((ub, pypi, real), open(C, 'wb'))

deps = {}; src = {}; deb = {}; given = {}
for c in ('main', 'universe'):
    p = None
    for l in open(f'{D}/pk-{c}', errors='replace'):
        if l.startswith('Package: '): p = l[9:].strip(); deps.setdefault(p, [])
        elif l.startswith('Source: '): src[p] = l.split()[1]
        elif l.startswith('Provides: '):   # old names, such as libasound2 for libasound2t64
            for v in l[10:].split(','): given.setdefault(re.split(r'[ (:]', v.strip())[0], p)
        elif l.startswith('Filename: '): deb[p] = l.split()[1]
        elif l.startswith('SHA256: '): deb[p] += ' ' + l.split()[1]
        elif l.startswith('Depends: ') and not deps[p]: deps[p] = [re.split(r'[ (:|]', x.strip())[0] for x in l[9:].split(',')]

def score(p, a, hit, want):
    n = re.sub(r'\d+(\.\d+)*$', '', re.sub(r'^lib|-dev$|-bin$|-utils$|-tools$|-core$|-cli$|-build$|-ocr$|-client$|-server$', '', p)).rstrip('-'); la = a.lower().split('.')[-1]
    s = src.get(p, p); h = la.replace('_', '-')
    return (2 * (OK[a] == a) + 3 * (la == p) + 3 * (h == s) + (h == s.removeprefix('lib')) + 2 * (la == n) + 2 * (la == p.removesuffix('-dev')) + bool(n and la.startswith(n)), not BAD.search(a), not re.search(r'\d', la), a.startswith('xorg.') is False, -len(a), -size[a])

def match(p):
    want = ub[p]
    # one kind decides: commands for a program, pkg-config for -dev, sonames for a library
    order = (('pc/', 'h/', 'so/') if p.endswith('-dev') else ('bin/', 'so/', 'font/', 'pc/', 'h/'))
    for kind in order:
        w = {k for k in want if k.startswith(kind)}
        if kind == 'so/' and p.startswith('lib'): w = {k for k in w if re.search(r'\.so\.\d', k)} or w
        known = {k for k in w if nix.get(k)}
        if not known: continue
        left, got = set(known), []
        while left and len(got) < 16:
            c = collections.Counter(a for k in left for a in nix[k])
            top = max(c.values()); best = max((a for a in c if c[a] >= top * .8), key=lambda a: score(p, a, c[a] >= top, w))
            now = {k for k in left if best in nix[k]}
            if got and len(known) - len(left) >= .8 * len(known): break
            got.append(best); left -= now
        done = known - left
        if len(done) >= len(w) * .5 or f'bin/{p}' in done: return got, sorted(done, key=lambda k: (0 if p in k else 1, len(k)))[:TOP]
    return False if [k for k in want if k.startswith('bin/')] else None

FIX = dict(l.rstrip('\n').split('\t', 1) for l in open(f'{D}/apt-fix.tsv') if l.strip() and l[0] != '#')
lost = set(); out = {}; stat = collections.Counter()
for p, v in FIX.items():   # a name that this release does not have must stop the release, not fail on a server
    f = v.split("\t"); missing = [a for a in f[1].split() if a not in OK] if f[0] == "nix" else []
    if missing: sys.exit(f"apt-fix.tsv: {p}: no such Nix package: {missing}")
for p in set(ub) | set(deps) | set(FIX):
    if FIX.get(p, '').startswith('deb'): w = [k for k in ub.get(p, ()) if k.startswith('bin/')]; out[p] = f'deb\t{deb[p]}\t{" ".join(w[:TOP])}\t{" ".join(deps[p])}'; continue
    if p in FIX: out[p] = FIX[p]; stat['fixed'] += 1; continue
    if p in pypi and not {k for k in ub[p] if k.startswith('bin/')}: out[p] = f'py\t{" ".join(sorted(pypi[p]))}\t'; stat['python'] += 1; continue
    # The C library, compiler runtime, boot and login parts belong to the server. Ubuntu's copies must never mix with them.
    if CORE.fullmatch(p): out[p] = 'base\t\t'; continue
    m = match(p)
    if m is False: lost.add(p)
    if m: out[p] = f'nix\t{" ".join(m[0])}\t{" ".join(m[1])}'; stat['matched'] += 1
def meta(p, seen=()):
    if p in out: return [p]
    if p in real: return [p]
    r = []
    for d in deps.get(p, []):
        if d not in seen and len(seen) < 4 and not re.match(r'(libc6|debconf|dpkg|init-system|adduser|lsb-|ucf|perl-base|python3$|python3:|default-dbus|passwd)', d): r += meta(d, (*seen, p))
    return r
for p in list(deps):
    if p not in out and p not in real and (m := list(dict.fromkeys(meta(p)))) and len(m) <= 25: out[p] = f'meta\t{" ".join(m)}\t'; stat['meta'] += 1
for p in deb:   # Nix has no such package: Ubuntu's own file, checked by its hash
    if p not in out: w = sorted((k for k in ub.get(p, ()) if k.startswith('bin/')), key=len)[:TOP]; out[p] = f'deb\t{deb[p]}\t{" ".join(w)}\t{" ".join(deps.get(p, []))}'; stat['deb'] += 1
for v, p in given.items():
    if v not in out and p in out: out[v] = f'meta\t{p}\t'; stat['other name'] += 1
for p, v in out.items():   # every other package also names Ubuntu's file, in case Nix has no ready copy
    if v.startswith(('nix\t', 'py\t')) and p in deb: out[p] = f'{v}\t{" ".join(deps.get(p, []))}\t{deb[p]}'
with open(f'{D}/apt.tsv', 'w') as f: f.writelines(f'{p}\t{v}\n' for p, v in sorted(out.items()))
# command -> package, for a command that is missing. Same name on both sides, a hand-checked line, or one of the pairs below.
cmds = {p: p for p, v in out.items() if v.startswith('nix\t') and f'bin/{p}' in v}
for p, v in FIX.items():
    f = v.split('\t')
    if f[0] == 'nix': cmds.update({k[4:]: p for k in f[2].split() if k.startswith('bin/') and k[4:] not in cmds})
for pair in """psql:postgresql-client-18 pg_dump:postgresql-client-18 initdb:postgresql-18 redis-cli:redis-tools dot:graphviz pdftotext:poppler-utils pdftoppm:poppler-utils
  Xvfb:xvfb xvfb-run:xvfb go:golang-go gofmt:golang-go ffprobe:ffmpeg convert:imagemagick magick:imagemagick rsvg-convert:librsvg2-bin nc:netcat-openbsd dig:dnsutils
  mkfs.ext4:e2fsprogs getfattr:attr lsmod:kmod modinfo:kmod clang++:clang clang-format:clang-format rustdoc:rustc ninja:ninja-build tesseract:tesseract-ocr soffice:libreoffice
  google-chrome:chromium google-chrome-stable:chromium java:default-jdk javac:default-jdk mysql:default-mysql-client lua:lua5.4 terraform:terraform 7z:7zip xclip:xclip php:php-cli rustup:rustup
  gpg:gnupg clang-tidy:clang-tidy lld:lld at:at aws:awscli gcloud:google-cloud-cli tofu:opentofu tsc:node-typescript lua5.4:lua5.4 python2:python2 pstree:psmisc killall:psmisc iptables:iptables
  ssh-keygen:openssh-client gs:ghostscript inotifywait:inotify-tools emacs:emacs-nox nvim:neovim batcat:bat ld.gold:binutils mkcert:mkcert glxinfo:mesa-utils vulkaninfo:vulkan-tools xset:x11-xserver-utils
  xrandr:x11-xserver-utils xdpyinfo:x11-utils xprop:x11-utils vncviewer:tigervnc-viewer import:imagemagick identify:imagemagick mogrify:imagemagick composite:imagemagick montage:imagemagick""".split():
    c, p = pair.split(':')
    if p in out: cmds[c] = p
    else: print('no package for', pair)
open(f'{D}/commands.tsv', 'w').writelines(f'{c}\t{p}\n' for c, p in sorted(cmds.items()))
print(len(cmds), 'commands')
print(len(lost), 'with commands that Nix lacks')
print(dict(stat), 'of', len(deps), 'packages')
