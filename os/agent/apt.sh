# apt, apt-get, apt-cache, dpkg, dpkg-query and add-apt-repository for an account without root.
# Installs the Nix package that ships the same files, into the agent's own /usr. See agent-root.nix.
# TABLE line:  ripgrep <tab> nix <tab> ripgrep <tab> bin/rg
# PATHS line:  ripgrep <tab> out=/nix/store/...-ripgrep-15.2.0
set -uo pipefail
STATE=$HOME/.local/state/apt        # one folder per package; also what the backup and the update read
MIRROR=https://archive.ubuntu.com/ubuntu
mkdir -p "$STATE/pkgs" "$STATE/roots" "$STATE/files"
self=$(basename "$0")
# Over SSH /usr is the server's own. T3's service manager is where the agent's /usr is.
[ -w /usr/bin ] || exec systemd-run --user --same-dir --quiet --collect --wait --pipe -- "/usr/bin/$self" "$@"

case $(uname -m) in
  aarch64) MULTIARCH=aarch64-linux-gnu; DEB_ARCH=arm64 ;;
  *) MULTIARCH=x86_64-linux-gnu; DEB_ARCH=amd64 ;;
esac

row() { [ "$DEB_ARCH" = amd64 ] || return 1; grep -m1 -P "^\Q$1\E\t" "$TABLE"; }
say() { [ "${QUIET:-0}" -ge 1 ] || echo "$*"; }
fail() { echo "E: $*" >&2; return 100; }
table_error() { echo "apt package tables for $DEB_ARCH are not generated yet; install native packages with nix/uv/cargo/npm or pass a local .deb file" >&2; return 1; }
clean_name() { local n=${1%%=*}; n=${n%%/*}; n=${n%:"$DEB_ARCH"}; echo "${n%+}"; }   # curl=8.1  curl/stable  curl:amd64

# Links everything below $1 into $2. Never replaces a file: the system's tools and the agent's own files win.
link_tree() { [ -d "$1" ] && mkdir -p "$2" && cp -Rs --no-preserve=mode --update=none "$1/." "$2/" 2>/dev/null; return 0; }

# fetch <attribute> <output>...: gets the store paths and links them at a fixed place, which updates can swap
fetch() {
  local attr=$1 o p; shift
  [ "$DEB_ARCH" = amd64 ] || { table_error; return 1; }
  local line; line=$(grep -m1 -P "^\Q$attr\E\t" "$PATHS") || return 1
  for o in "$@"; do
    p=$(tr ' ' '\n' <<<"${line#*$'\t'}" | sed -n "s/^$o=//p"); [ -n "$p" ] || continue
    nix-store --realise "$p" --max-jobs 0 --add-root "$STATE/roots/$attr.$o" >/dev/null 2>"$STATE/error" && continue
    nix build --max-jobs 0 "nixpkgs#$attr^$o" --out-link "$STATE/new" 2>"$STATE/error" || return 1
    p=$(readlink -f "$STATE"/new*); rm -f -- "$STATE"/new*; nix-store --realise "$p" --add-root "$STATE/roots/$attr.$o" >/dev/null || return 1
  done
}

# Headers and pkg-config files that a -dev package needs from other packages
link_dev() {
  # features.h means another C library. Its headers in /usr/include would break every ordinary compile.
  local d=$1 x; [ ! -e "$d/include/features.h" ] || return 0
  link_tree "$d/include" /usr/include; link_tree "$d/lib" /usr/lib; link_tree "$d/share/pkgconfig" /usr/share/pkgconfig
  for x in $(cat "$d/nix-support/propagated-build-inputs" 2>/dev/null); do
    case " $SEEN " in *" $x "*) continue ;; esac; SEEN="$SEEN $x"; link_dev "$x"
  done
}

install_nix() { # <ubuntu name> <attributes> <files to expect>
  local a r extra dev=${4:-0}; case "$1 $3" in *-dev\ * | *" pc/"* | *" h/"*) dev=1 ;; esac
  for a in $2; do
    extra="man"; [ $dev = 0 ] || extra="dev"
    fetch "$a" out bin lib $extra || return 1
    for r in "$STATE/roots/$a".*; do
      link_tree "$r/bin" /usr/bin; link_tree "$r/lib" /usr/lib; link_tree "$r/share" /usr/share; link_tree "$r/share/fonts" "$HOME/.local/share/fonts"
      [ $dev = 0 ] || { SEEN=""; link_dev "$r"; }
    done
  done
}

# Creates missing directory components, recording only brand-new real directories.
make_dirs() { # <file list or empty> <relative directory>
  local list=$1 path=$2 part cur='' target canon
  local -a parts
  IFS=/ read -r -a parts <<< "$path"
  for part in "${parts[@]}"; do
    [ -n "$part" ] || continue
    cur=${cur:+$cur/}$part
    if [ -L "/$cur" ]; then
      target=$(readlink "/$cur")
      canon=$(readlink -f "/$cur" 2>/dev/null || true)
      if { [[ "$target" == /run/current-system/* || "$target" == /nix/store/* || "$target" == "$STATE"/roots/* ]] || { [[ "$target" == /* ]] && [[ "$canon" == /nix/store/* ]]; }; } && [ -d "$canon" ]; then
        rm -f -- "/$cur" || return 1
        mkdir -p "/$cur" || return 1
        cp -Rs --no-preserve=mode "$target/." "/$cur/" || return 1
        continue
      fi
    fi
    [ ! -d "/$cur" ] || continue
    if [ -e "/$cur" ] || [ -L "/$cur" ]; then return 1; fi
    mkdir -- "/$cur" || return 1
    [ -z "$list" ] || printf 'd %s\n' "$cur" >> "$list"
  done
}

unpack_deb() { # <file> [auto] [package name]: programs from .deb files run through nix-ld, like any downloaded program
  local t pkg=${3:-} auto=0 d rel src dst list="" dest copy parent canon_dest lt lt_raw lt_base lt_parent lt_canon
  local -A seen_dest=()
  t=$(mktemp -d) || return 1
  if ! dpkg-deb -x "$1" "$t"; then chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; fi
  [ -n "$pkg" ] || pkg=$(dpkg-deb -f "$1" Package 2>/dev/null || true)
  [ "${2:-}" != auto ] || auto=1
  for d in bin sbin lib; do
    [ ! -d "$t/$d" ] || { mkdir -p "$t/usr/$d"; cp -a "$t/$d/." "$t/usr/$d/"; rm -rf -- "${t:?}/$d"; }
  done
  if [ -n "$pkg" ]; then
    mkdir -p "$STATE/files"
    list=$(mktemp "$STATE/files/$pkg.list.XXXXXX") || { rm -rf -- "${t:?}"; return 1; }
  fi
  copy=$t/.apt-copy-list
  : > "$copy" || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; }
  while IFS= read -r -d '' src; do
    rel=${src#"$t"/}
    case "/$rel" in */../* | */..) echo "E: refusing unsafe path in package: $rel" >&2; [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1 ;; esac
    if [ -L "$src" ] || [ ! -d "$src" ]; then
      case "$rel" in */*) make_dirs "$list" "${rel%/*}" || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; } ;; esac
      dst=/$rel
      parent=$(realpath -m -- "${dst%/*}")
      canon_dest=${parent%/}/${dst##*/}
      if [ -L "$src" ]; then
        lt=$(readlink "$src") || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; }
        case $lt in
          /*) lt_raw=$lt ;;
          *) lt_raw="$parent/$lt" ;;
        esac
        while [ "$lt_raw" != / ] && [ "${lt_raw%/}" != "$lt_raw" ]; do lt_raw=${lt_raw%/}; done
        lt_base=$(basename -- "$lt_raw")
        case $lt_base in
          / | . | ..) lt_canon=$(realpath -m -- "$lt_raw") ;;
          *)
            lt_parent=$(realpath -m -- "$(dirname -- "$lt_raw")")
            lt_canon="${lt_parent%/}/$lt_base"
            ;;
        esac
        if [ "$lt_canon" = "$canon_dest" ]; then continue; fi
      fi
      if [ -n "${seen_dest[$canon_dest]:-}" ]; then continue; fi
      seen_dest["$canon_dest"]=1
      if [ -e "$dst" ] || [ -L "$dst" ]; then
        [ "$auto" = 0 ] || continue
        if [ -d "$dst" ] && [ ! -L "$dst" ]; then echo "E: package file $rel conflicts with a directory" >&2; [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; fi
      fi
      printf '%s\0' "$rel" >> "$copy" || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; }
      [ -z "$list" ] || printf 'f %s\n' "$rel" >> "$list" || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; }
    else
      make_dirs "$list" "$rel" || { [ -z "$list" ] || rm -f -- "$list"; chmod -R u+w "$t" 2>/dev/null || true; rm -rf -- "${t:?}"; return 1; }
    fi
  done < <(
    for d in usr opt srv; do [ ! -d "$t/$d" ] || find "$t/$d" -mindepth 1 ! -type l -print0; done | sort -z
    for d in usr opt srv; do [ ! -d "$t/$d" ] || find "$t/$d" -mindepth 1 -type l -print0; done | sort -z
  )
  if [ -s "$copy" ]; then
    if ! tar -C "$t" -cf - --no-recursion --null -T "$copy" | tar -C / --unlink-first -xpf -; then
      [ -z "$list" ] || rm -f -- "$list"
      chmod -R u+w "$t" 2>/dev/null || true
      rm -rf -- "${t:?}"
      return 1
    fi
  fi
  chmod -R u+w "$t" 2>/dev/null || true
  rm -rf -- "${t:?}"
  if [ -n "$pkg" ]; then
    dest=$STATE/files/$pkg.list
    if [ -e "$dest" ]; then
      if ! cat -- "$dest" "$list" | awk '!seen[$0]++' > "$list.new"; then rm -f -- "$list" "$list.new"; return 1; fi
      mv -f -- "$list.new" "$list" || { rm -f -- "$list" "$list.new"; return 1; }
    fi
    mv -f -- "$list" "$dest" || { rm -f -- "$list"; return 1; }
  fi
}

# Downloads every Ubuntu file that the named packages lead to, many at once. install_deb checks and unpacks them.
# TABLE line:  figlet-x <tab> deb <tab> pool/f.deb 9f86d0... <tab> bin/x <tab> libc6 libfoo1
download_all() {
  [ "$DEB_ARCH" = amd64 ] || { table_error; return 1; }
  mkdir -p "$STATE/debs"
  awk -F'\t' -v names="$*" -v dir="$STATE" -v mirror="$MIRROR" '
    $2 == "deb"  { next_of[$1] = $5; split($3, f, " "); file[$1] = f[1]; hash[$1] = f[2] }
    $2 == "meta" { next_of[$1] = $3 }
    END {
      n = split(names, todo, " ")
      for (i = 1; i <= n; i++) {
        p = todo[i]; if (seen[p]++ || (getline line < (dir "/pkgs/" p)) > 0) continue
        if (file[p]) printf "url = \"%s/%s\"\noutput = \"%s/debs/%s\"\n", mirror, file[p], dir, hash[p]
        m = split(next_of[p], more, " "); for (j = 1; j <= m; j++) todo[++n] = more[j]
      }
    }' "$TABLE" > "$STATE/downloads"
  [ ! -s "$STATE/downloads" ] || curl -fsSL --parallel --parallel-max 12 -K "$STATE/downloads" 2>"$STATE/error" || true   # a missing one is fetched again below
}

install_deb() { # <ubuntu name> <path and hash> <dependencies> [auto]: Ubuntu's own file
  [ "$DEB_ARCH" = amd64 ] || { table_error; return 1; }
  local f r; for f in $3; do [ -n "$(row "$f")" ] && { install_one "$f" auto || return; }; done
  f=$STATE/debs/${2#* }; mkdir -p "$STATE/debs"; good() { echo "${2#* }  $f" | sha256sum -c --quiet - >/dev/null 2>&1; }
  good "$@" || { curl -fsSL -o "$f" "$MIRROR/${2% *}"; good "$@"; } && unpack_deb "$f" "${4:-}" "$(clean_name "$1")"; r=$?; rm -f -- "$f"
  [ $r = 0 ] || fail "Failed to fetch $1"
}

install_one() { # <ubuntu name> [auto]
  local p kind what proof deps f line; p=$(clean_name "$1")
  [ "$DEB_ARCH" = amd64 ] || { table_error; return 1; }
  [ -e "$STATE/pkgs/$p" ] && return 0
  # Some packages need each other in a circle
  case " ${BUSY:=} " in *" $p "*) return 0 ;; esac; BUSY="$BUSY $p"
  line=$(row "$p") || { fail "Unable to locate package $p"; return; }
  local spare; spare=$(cut -f6 <<<"$line")
  # A plain `read` would merge empty fields
  kind=$(cut -f2 <<<"$line"); what=$(cut -f3 <<<"$line"); proof=$(cut -f4 <<<"$line"); deps=$(cut -f5 <<<"$line")
  case $kind in
    base) ;;
    meta) for f in $what; do install_one "$f" auto || return; done ;;
    nix) check "$p" "$proof" all || { say "Setting up $p ..."
        # Some commands are in the part for developers, such as musl-gcc
        if install_nix "$p" "$what" "$proof" && { alias_names "$p"; check "$p" "$proof" 2>/dev/null || { install_nix "$p" "$what" "$proof" 1; check "$p" "$proof" 2>/dev/null; }; }; then :
        elif [ -n "$spare" ]; then install_deb "$p" "$spare" "$deps" "${2:-}" || return # no ready copy, or a file is missing. Never compile: that can take hours
        else fail "Failed to fetch $p: $(tail -n1 "$STATE/error" | cut -c1-200)"; return; fi; } ;;
    # In the first seconds after the very first start, Python is still being set up: this waits for it
    py) say "Setting up $p ..."; command -v pip3 >/dev/null || systemctl --user start agent-home; pip3 install -q --disable-pip-version-check $what 2>"$STATE/error" || install_deb "$p" "$spare" "$deps" || return ;;
    deb) say "Setting up $p ..."; install_deb "$p" "$what" "$deps" "${2:-}" || return ;;
  esac
  alias_names "$p"
  # Ubuntu's own file was checked by its hash
  [ $kind = deb ] || [ -n "$spare" ] || check "$p" "$proof" || return
  echo "${2:-manual}" > "$STATE/pkgs/$p"
  [ -e "/etc/systemd/user/$(service_of "$p").service" ] && start_service "$(service_of "$p")"
  return 0
}

# An install counts only when the files that Ubuntu's package has can really be used
check() {
  local f n ok=0 total=0
  for f in $2; do n=${f#*/}; total=$((total + 1))
    case $f in
      bin/*) [ -x "/usr/bin/$n" ] || [ -x "$HOME/.local/bin/$n" ] ;; pc/*) [ -e "/usr/lib/pkgconfig/$n" ] || [ -e "/usr/share/pkgconfig/$n" ] ;;
      so/*) ls /usr/lib/"$n"* >/dev/null 2>&1 ;; h/*) [ -e "/usr/include/$n" ] ;; font/*) [ -n "$(find -L "$HOME/.local/share/fonts" -name "$n" -print -quit 2>/dev/null)" ] ;;
    esac && ok=$((ok + 1))
  done
  [ "${3:-}" != all ] || { [ $total -gt 0 ] && [ $ok = $total ]; return; }
  [ $total = 0 ] || [ $((ok * 2)) -ge $total ] || fail "$1 was fetched, but its files are missing: $2"
}

# Names under which Ubuntu, or a vendor's own package, ships the command
alias_names() {
  local a; case $1 in
    chromium* | google-chrome*) for a in google-chrome-stable chromium-browser; do ln -sfn chromium "/usr/bin/$a"; done ;;
    nginx*) # Debian's nginx reads /etc/nginx, Nix's reads its own folder
      rm -f /usr/bin/nginx; printf '#!/bin/sh\nexec %s/bin/nginx -e stderr -c /etc/nginx/nginx.conf "$@"\n' "$STATE/roots/nginx.out" > /usr/bin/nginx; chmod +x /usr/bin/nginx ;;
    terraform | opentofu) ln -sfn tofu /usr/bin/terraform ;; fd-find) ln -sfn fd /usr/bin/fdfind ;; bat) ln -sfn bat /usr/bin/batcat ;;
  esac
}

service_of() { case $1 in postgresql*) echo postgresql ;; redis | redis-server) echo redis-server ;; mysql-server | mariadb-server) echo mariadb ;; nginx*) echo nginx ;; *) echo "none-$1" ;; esac; }
start_service() {
  local u=$1 svc=/etc/systemd/user/$1.service wants=$HOME/.config/systemd/user/default.target.wants
  if [ -e "$svc" ]; then
    # A systemd.packages unit lives in the immutable store. Link to its stable /etc path, never to the old store path.
    mkdir -p "$wants"
    ln -sfn "$svc" "$wants/$u.service"
    systemctl --user daemon-reload >/dev/null 2>"$STATE/error" || { fail "$1 is installed, but its service does not load: $(tail -n1 "$STATE/error")"; return; }
    systemctl --user start "$u" >/dev/null 2>"$STATE/error" || { fail "$1 is installed, but its service does not start: $(tail -n1 "$STATE/error")"; return; }
  else
    systemctl --user enable --now "$u" >/dev/null 2>"$STATE/error" || fail "$1 is installed, but its service does not start: $(tail -n1 "$STATE/error")"
  fi
}

remove_one() { # links that now lead nowhere go with the package
  local p a f u line rel; p=$(clean_name "$1"); [ -e "$STATE/pkgs/$p" ] || { say "Package '$p' is not installed, so not removed"; return 0; }
  u=$(service_of "$p")
  rm -f -- "$HOME/.config/systemd/user/default.target.wants/$u.service" "$HOME/.config/systemd/user/multi-user.target.wants/$u.service"
  systemctl --user disable --now "$u" >/dev/null 2>&1 || true
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  if [ -e "$STATE/files/$p.list" ]; then
    while IFS= read -r line; do
      case "$line" in
        "d "*) continue ;;
        "f "*) rel=${line#f } ;;
        *) rel=$line; case "$rel" in */ | usr/sbin | "usr/lib/$MULTIARCH") continue ;; esac ;;
      esac
      case "$rel" in "" | /* | *../* | */..) continue ;; esac
      case "$rel" in usr/* | opt/* | srv/*) ;; *) continue ;; esac
      if [ -f "/$rel" ] || [ -L "/$rel" ]; then rm -f -- "/$rel"; fi
    done < "$STATE/files/$p.list"
    while IFS= read -r line; do
      case "$line" in
        "f "*) continue ;;
        "d "*) rel=${line#d } ;;
        *) rel=$line; case "$rel" in */) continue ;; esac ;;
      esac
      case "$rel" in "" | /* | *../* | */..) continue ;; esac
      case "$rel" in usr/* | opt/* | srv/*) ;; *) continue ;; esac
      if [ -d "/$rel" ] && [ ! -L "/$rel" ]; then rmdir -- "/$rel" 2>/dev/null || true; fi
    done < <(sort -r "$STATE/files/$p.list")
    rm -f -- "$STATE/files/$p.list"
  fi
  rm -f -- "$STATE/pkgs/$p"
  for a in $(row "$p" | awk -F'\t' '$2 == "nix" {print $3}'); do
    # Another package can use the same Nix package
    for f in "$STATE"/pkgs/*; do [ -e "$f" ] && row "$(basename "$f")" | awk -F'\t' '$2 == "nix" {print $3}' | tr ' ' '\n' | grep -x -- "$a" >/dev/null && continue 2; done
    rm -f -- "$STATE/roots/$a".*
  done
  find /usr -xtype l -lname "$STATE/roots/*" -delete; say "Removing $p ..."
}

# After a system update: the same packages from the new release. Links in /usr stay, their targets are swapped.
refresh() {
  local a o r=0 l
  [ "$DEB_ARCH" = amd64 ] || { table_error; return 1; }
  for l in "$STATE"/roots/*; do [ -L "$l" ] || continue; o=${l##*.}; a=$(basename "${l%.*}"); fetch "$a" "$o" || r=1; done
  # Only when all were fetched: without internet every link looks broken, and deleting them would lose the package
  [ $r != 0 ] || find /usr -xtype l -lname "$STATE/roots/*" -delete; return $r
}

installed() { ls "$STATE/pkgs"; }
is_installed() { [ -e "$STATE/pkgs/$1" ] || [ "$(row "$1" | cut -f2)" = base ]; }

root_owner() { # <attr>
  local m a
  for m in "$STATE"/pkgs/*; do
    [ -e "$m" ] || continue
    a=$(row "$(basename "$m")" | cut -f3)
    case " $a " in *" $1 "*) basename "$m"; return 0 ;; esac
  done
  printf '%s\n' "$1"
}

dpkg_main() {
  case ${1:-} in
    --print-architecture) echo "$DEB_ARCH" ;; --print-foreign-architectures) ;; --version) echo "Debian 'dpkg' package management program version 1.23.0 ($DEB_ARCH)." ;;
    -i | --install) shift; local f d pkg; for f in "$@"; do
        pkg=$(dpkg-deb -f "$f" Package)
        for d in $(dpkg-deb -f "$f" Depends | tr ',' '\n' | sed 's/[ (|].*//;s/^ *//' | sort -u) $(dpkg-deb -f "$f" Depends | tr ',' '\n' | sed -E 's/^ +//;s/[ (|].*//' | sort -u); do [ -n "$(row "$d")" ] && install_one "$d" auto; done
        unpack_deb "$f" "" "$pkg" || return; echo manual > "$STATE/pkgs/$pkg"; done ;;
    -s | --status | -W | --show) shift; local p r=0; for p in "$@"; do case $p in -*) continue ;; esac
        if is_installed "$p"; then printf 'Package: %s\nStatus: install ok installed\nArchitecture: %s\n' "$p" "$DEB_ARCH"; else echo "dpkg-query: package '$p' is not installed" >&2; r=1; fi; done; return $r ;;
    -l | --list) shift; local p r=0; if [ $# = 0 ]; then installed | sed "s/^/ii  /;s/\$/  nix  $DEB_ARCH/"; return; fi
        for p in "$@"; do if is_installed "$p"; then echo "ii  $p  nix  $DEB_ARCH"; else echo "dpkg-query: no packages found matching $p" >&2; r=1; fi; done; return $r ;;
    -L | --listfiles) shift; local p f a line kind what found r=0; for p in "$@"; do
        p=$(clean_name "$p")
        if [ -e "$STATE/files/$p.list" ]; then sed -E 's/^[fd] //; s|^|/|' "$STATE/files/$p.list"; continue; fi
        found=0; line=$(row "$p") || true; kind=$(cut -f2 <<<"$line"); what=$(cut -f3 <<<"$line")
        if [ "$kind" = nix ] || [ "$kind" = meta ]; then
          for a in $what; do
            for f in "$STATE"/roots/"$a".*; do
              [ -e "$f" ] || [ -L "$f" ] || continue
              readlink -f "$f" || printf '%s\n' "$f"
              found=1
            done
          done
        fi
        [ "$found" = 1 ] || { echo "dpkg-query: package '$p' is not installed" >&2; r=1; }
      done; return $r ;;
    -S | --search) shift; local pat rel l pkg f target attr owner found p bin r=0; for pat in "$@"; do
        found=0; rel=${pat#/}
        bin=""
        case "$pat" in
          /usr/bin/* | usr/bin/* | /bin/* | bin/*) bin=${pat##*/} ;;
          */*) ;;
          "") ;;
          *) bin=$pat ;;
        esac
        case "$bin" in "" | */*) bin="" ;; esac
        for l in "$STATE"/files/*.list; do
          [ -e "$l" ] || continue; pkg=$(basename "$l" .list)
          while IFS= read -r f; do
            case "$f" in "f "* | "d "*) f=${f#??} ;; esac
            case "/$f" in *"$pat"*) printf '%s: /%s\n' "$pkg" "$f"; found=1 ;; esac
          done < "$l"
        done
        for f in "$STATE"/roots/*; do
          [ -e "$f" ] || [ -L "$f" ] || continue
          target=$(readlink -f "$f" 2>/dev/null || true); [ -n "$target" ] || continue
          attr=${f##*/}; attr=${attr%.*}; owner=$(root_owner "$attr")
          if [ -n "$bin" ] && [ -e "$target/bin/$bin" ]; then printf '%s: /usr/bin/%s\n' "$owner" "$bin"; found=1; fi
          case "$target" in *"$pat"*) printf '%s: %s\n' "$owner" "$target"; found=1 ;; esac
          [ ! -d "$target" ] || [ -z "$rel" ] || while IFS= read -r p; do
            [ -n "$p" ] || continue
            printf '%s: %s\n' "$owner" "$p"; found=1
          done < <(find "$target" \( -type f -o -type l \) -path "*$rel*" 2>/dev/null)
        done
        [ "$found" = 1 ] || { echo "dpkg-query: no path found matching pattern $pat" >&2; r=1; }
      done; return $r ;;
    --configure | --add-architecture) ;;
    *) dpkg-deb "$@" ;;
  esac
}

apt_mark() {
  local cmd=${1:-} p status
  [ $# -gt 0 ] && shift
  case $cmd in
    showmanual)
      for p in "$STATE"/pkgs/*; do
        [ -e "$p" ] || continue
        status=$(cat "$p")
        if [ "$status" != manual ]; then continue; fi
        basename "$p"
      done ;;
    showauto)
      for p in "$STATE"/pkgs/*; do
        [ -e "$p" ] || continue
        status=$(cat "$p")
        if [ "$status" = manual ]; then continue; fi
        basename "$p"
      done ;;
    showhold) ;;
    manual | auto)
      for p in "$@"; do
        p=$(clean_name "$p")
        [ ! -e "$STATE/pkgs/$p" ] || echo "$cmd" > "$STATE/pkgs/$p"
      done ;;
    hold | unhold) ;;
    *) return 0 ;;
  esac
}

update_alternatives() {
  local link name path store=$STATE/alternatives
  case ${1:-} in
    --install)
      shift
      [ $# -ge 3 ] || return 0
      link=$1; name=$2; path=$3
      mkdir -p "$store" "$(dirname "$link")"
      printf '%s\n' "$link" > "$store/$name.link"
      [ -e "$path" ] || [ -L "$path" ] || return 0
      ln -sfn "$path" "$link" ;;
    --set)
      shift
      [ $# -ge 2 ] || return 0
      name=$1; path=$2
      case "$name" in "" | */*) echo "update-alternatives: error: no alternatives for $name" >&2; return 1 ;; esac
      if [ ! -e "$store/$name.link" ]; then echo "update-alternatives: error: no alternatives for $name" >&2; return 1; fi
      link=$(cat "$store/$name.link")
      mkdir -p "$(dirname "$link")"
      ln -sfn "$path" "$link" ;;
    --remove)
      shift
      [ $# -ge 1 ] || return 0
      if [ -e "$store/$1.link" ]; then link=$(cat "$store/$1.link"); [ ! -L "$link" ] || rm -f -- "$link"; rm -f -- "$store/$1.link"; fi ;;
    --auto) return 0 ;;
    --display | --query)
      shift
      [ $# -ge 1 ] || return 0
      name=$1
      if [ -L "$name" ]; then link=$name; elif [ -e "$store/$name.link" ]; then link=$(cat "$store/$name.link"); else return 0; fi
      [ ! -L "$link" ] || printf '%s: %s\n' "$link" "$(readlink "$link")" ;;
    --list)
      shift
      [ $# -ge 1 ] || return 0
      name=$1
      if [ -L "$name" ]; then link=$name; elif [ -e "$store/$name.link" ]; then link=$(cat "$store/$name.link"); else return 0; fi
      [ ! -L "$link" ] || readlink "$link" ;;
    --get-selections) return 0 ;;
  esac
}

case $self in
  dpkg | dpkg-query) dpkg_main "$@"; exit ;;
  add-apt-repository | apt-key | dpkg-reconfigure) exit 0 ;;
  apt-mark) apt_mark "$@"; exit ;;
  update-alternatives) update_alternatives "$@"; exit ;;
esac

cmd=""; names=(); QUIET=0; DRY=0
while [ $# -gt 0 ]; do
  case $1 in
    -o | -t | -c) shift ;; -qq | -q=2) QUIET=2 ;; -q | --quiet) QUIET=1 ;; -s | --simulate | --dry-run) DRY=1 ;; -*) names+=() ;;
    *) if [ -z "$cmd" ]; then cmd=$1; else names+=("$1"); fi ;;
  esac; shift
done
# Like apt, an install of what is there already does not wait for other installs
ready() {
  case $1 in ./* | /*) return 1 ;; esac
  local p kind; p=$(clean_name "$1"); [ -e "$STATE/pkgs/$p" ] && return; kind=$(row "$p" | cut -f2)
  case $kind in base) true ;; nix) check "$p" "$(row "$p" | cut -f4)" all ;; *) false ;; esac; }
if [ "$cmd" = install ] && [ ${#names[@]} -gt 0 ]; then
  for p in "${names[@]}"; do ready "$p" || { p=""; break; }; done; [ -z "$p" ] || exit 0
fi
exec 9>"$STATE/lock"; case $cmd in install | reinstall | remove | purge | upgrade | full-upgrade | dist-upgrade | senorvps-refresh) flock 9 ;; esac
case $cmd in
  install | reinstall)
    # Like apt: an unknown name stops everything before any change
    for p in "${names[@]}"; do
      case $p in
        ./* | /*) ;;
        *)
          [ "$DEB_ARCH" = amd64 ] || { table_error; exit 1; }
          [ -n "$(row "$(clean_name "$p")")" ] || { fail "Unable to locate package $(clean_name "$p")"; exit 100; }
          ;;
      esac
    done
    [ $DRY = 1 ] && exit 0
    [ "$DEB_ARCH" != amd64 ] || download_all "${names[@]}"
    for p in "${names[@]}"; do case $p in ./* | /*) dpkg_main -i "$p" ;; *) install_one "$p" ;; esac || exit 100; done ;;
  remove | purge) for p in "${names[@]}"; do remove_one "$p"; done ;;
  upgrade | full-upgrade | dist-upgrade | senorvps-refresh) refresh ;;
  search)
    [ "$DEB_ARCH" = amd64 ] || { table_error; exit 1; }
    grep -iP "^[^\t]*\Q${names[0]:-}\E" "$TABLE" | cut -f1 | head -n 60 ;;
  show | policy | madison)
    [ "$DEB_ARCH" = amd64 ] || { table_error; exit 1; }
    for p in "${names[@]}"; do [ -n "$(row "$p")" ] || { fail "No packages found"; exit 100; }; printf 'Package: %s\nInstalled: %s\n' "$p" "$(is_installed "$p" && echo yes || echo no)"; done ;;
  list) installed ;;
  update | autoremove | autoclean | clean | check | build-dep | "") ;;
  *) fail "Invalid operation $cmd"; exit 100 ;;
esac
