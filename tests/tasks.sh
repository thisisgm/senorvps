#!/run/current-system/sw/bin/bash
# each task: name | command. Runs as agent, in its own dir, prints ok/FAIL and last error line
cd ~ || exit; mkdir -p w log; export CI=1 npm_config_yes=true
t(){ local n=$1 l=$2; [ -z "${ONLY:-}" ] || case " $ONLY " in *" $n "*) ;; *) return 0;; esac; shift 2; mkdir -p ~/w/$n; ( cd ~/w/$n || exit; s=$(date +%s); timeout $l bash -c "$*" > ~/log/$n 2>&1; r=$?; [ $r = 0 ] && echo "ok    $n $(( $(date +%s)-s ))s" || echo "FAIL  $n rc=$r $(grep -viE '^\s*$|npm notice|^\s+at |^}' ~/log/$n | grep -iE 'error|not found|cannot|denied|unable|no such|fail|missing|externally|read-only' | head -1 | cut -c1-210)" ); }
a(){ t sheb_bash 5 'printf "#!/bin/bash\necho hi\n">x; chmod +x x; ./x'
t sheb_py 5 'printf "#!/usr/bin/python3\nprint(1)\n">x; chmod +x x; ./x'
t sheb_env_py 5 'printf "#!/usr/bin/env python3\nprint(1)\n">x; chmod +x x; ./x'
t usrbin_git 5 '/usr/bin/git --version'; t usrbin_make 5 '/usr/bin/make --version'
t python3 5 'python3 -c "print(1)"'; t python 5 'python -c "print(1)"'
t sudo 5 'sudo -n true'; t apt 5 'apt-get install -y jq'; t pip 40 'pip install requests'
t usrlocal 5 'echo x > /usr/local/bin/x'; t crontab 5 'echo "* * * * * true" | crontab -'
t tz 5 'TZ=America/New_York date | grep -E "E[SD]T"'; t zoneinfo 5 'ls /usr/share/zoneinfo/UTC'
t cabundle 5 'ls /etc/ssl/certs/ca-certificates.crt'; t oscert_ssl 5 'openssl version'
t cc 20 'printf "#include <stdio.h>\nint main(){puts(\"hi\");}" >a.c; gcc a.c -o a && ./a'
t gdbmisc 5 'nc -h; netstat -V; xxd -v; tree --version; rsync --version; vim --version; nano --version; less --version; man --version'
for c in python3 perl nc netstat ss xxd tree rsync vim nano less man ping dig ip ifconfig make cmake clang go cargo rustc java ruby php psql redis-cli docker sudo systemctl journalctl crontab at zip unzip xz bzip2 zstd patch diff strace ltrace gdb envsubst awk sed host whois socat screen parallel yq chromium google-chrome ffmpeg convert magick sqlite3 openssl gpg sshpass pip pip3 pipx poetry corepack yarn npx vp deno tsx tsc aws gcloud kubectl terraform cloudflared mise nvm; do command -v $c >/dev/null || printf '%s ' $c; done > ~/log/_missing
t systemctl_user 5 'systemctl --user list-units --no-legend'; t bgjob 5 'systemd-run --user --unit=j1 sleep 30 && systemctl --user is-active j1'
t journal_user 5 'journalctl --user -n 3'; t hosts_edit 5 'echo "127.0.0.1 a.test" >> /etc/hosts'; t port80 6 'timeout 2 node -e "require(\"http\").createServer().listen(80)"; [ $? = 124 ]'
t inotify 5 '[ $(cat /proc/sys/fs/inotify/max_user_watches) -ge 500000 ]'; t nofile 5 '[ $(ulimit -n) -ge 65536 ]'; t shm 5 'df -h /dev/shm'; }
b(){ t npm_g 60 'npm install -g typescript && tsc --version'; t npx 60 'npx cowsay hi'; t corepack 30 'corepack enable && yarn --version'
t sharp 90 'npm init -y >/dev/null; npm i sharp && node -e "require(\"sharp\")({create:{width:9,height:9,channels:3,background:\"red\"}}).png().toBuffer().then(b=>console.log(b.length))"'
t esbuild 60 'npm init -y >/dev/null; npm i esbuild && npx esbuild --version'
t bettersqlite 150 'npm init -y >/dev/null; npm i better-sqlite3 && node -e "new (require(\"better-sqlite3\"))(\":memory:\")"'
t nodegyp 150 'npm init -y >/dev/null; npm i bufferutil --build-from-source && npx -y node-gyp --version && cd node_modules/bufferutil && npx node-gyp rebuild'
t vite_app 120 'npm create vite@latest app -- --template react-ts --no-interactive; cd app && npm i && npm run build'
t prisma 100 'npm init -y >/dev/null; npm i prisma@6 @prisma/client@6; mkdir -p prisma; printf "datasource db {\nprovider=\"sqlite\"\nurl=\"file:./d.db\"\n}\ngenerator client {\nprovider=\"prisma-client-js\"\n}\nmodel A {\nid Int @id\n}\n" > prisma/schema.prisma; npx prisma db push && node -e "const {PrismaClient}=require(\"@prisma/client\");new PrismaClient().a.count().then(console.log)"'
t node_pinned 90 'npm init -y >/dev/null; pnpm env use --global 22 || pnpm runtime set node 22 -g; pnpm --package=node@22 dlx node --version'
t nvm 90 'curl -fsSo- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash; . ~/.nvm/nvm.sh; nvm install 22 && node --version'
t playwright 170 'npm init -y >/dev/null; npm i playwright && npx playwright install --with-deps chromium && node -e "(async()=>{const b=await require(\"playwright\").chromium.launch();const p=await b.newPage();await p.setContent(\"<h1>hi</h1>\");await p.screenshot({path:\"a.png\"});await b.close();console.log(\"shot\")})().catch(e=>{console.error(e.message);process.exit(1)})"'
t playwright_deps 60 'npx -y playwright install-deps chromium'; t wrangler 100 'npx -y wrangler --version && npm init -y >/dev/null && npm i workerd && ./node_modules/.bin/workerd --version'; }
c(){ t uv_numpy 90 'uv venv -p 3.13 && uv pip install numpy pandas && .venv/bin/python -c "import numpy,pandas;print(numpy.__version__)"'
t uv_run 60 'uv run --with requests python -c "import requests;print(1)"'; t uv_tool 60 'uv tool install ruff && ruff --version'
t opencv 100 'uv venv && uv pip install opencv-python-headless opencv-python && .venv/bin/python -c "import cv2;print(cv2.__version__)"'
t psycopg 60 'uv venv && uv pip install psycopg2-binary && .venv/bin/python -c "import psycopg2"'; t weasy 60 'uv venv && uv pip install weasyprint && .venv/bin/python -c "import weasyprint"'
t rustup 170 'curl -fsS https://sh.rustup.rs | sh -s -- -y --profile minimal && . ~/.cargo/env && cargo init --name z && cargo add openssl reqwest 2>/dev/null; cargo build'
t go_dl 90 'curl -fsSL https://go.dev/dl/go1.25.0.linux-amd64.tar.gz | tar xz; printf "package main\nimport \"net/http\"\nfunc main(){_,e:=http.Get(\"https://example.com\");println(e==nil)}" > m.go; ./go/bin/go run m.go'
t bun_sh 60 'curl -fsSL https://bun.sh/install | bash && ~/.bun/bin/bun --version'; t deno_sh 60 'curl -fsSL https://deno.land/install.sh | sh -s -- -y && ~/.deno/bin/deno --version'
t mise 90 'curl -fsS https://mise.run | sh && ~/.local/bin/mise use -g node@22 python@3.13 && ~/.local/bin/mise exec -- node --version'
t skip 1 true; t missing_auto 60 "cowsay hi"; t missing_ffmpeg 100 "ffmpeg -version"; t venv_std 60 "python3 -m venv v && v/bin/pip install numpy && v/bin/python -c \"import numpy\""; t pip_import 60 "pip install numpy && python3 -c \"import numpy\""; t nixrun 100 "nix run nixpkgs#hello"; t nixshell 100 "nix shell nixpkgs#postgresql_18 -c bash -c \"initdb -D d >/dev/null && pg_ctl -D d -o \\\"-k /tmp -p 5444\\\" -w start\"; r=\$?; exit \$r"
t docker 60 'docker run --rm docker.io/library/alpine:3.21 echo hi'; t ghcli 10 'gh --version'; }
d(){ for c in "ffmpeg -version" "psql --version" "redis-cli --version" "terraform -version" "php --version" "convert -version" "yq --version" "java -version" "cloudflared --version" "chromium --version" "cargo --version" "go version"; do t "use_${c%% *}" 100 "$c"; done
t login_shell 20 'env -u __NIXOS_SET_ENVIRONMENT_DONE bash -lc "sudo id -un && command -v apt && [ \$(command -v sudo) = /usr/bin/sudo ]"'; t unknown_cmd 10 'nosuchcmd_zz; [ $? = 127 ]'; t stable_c 30 'printf "#include <stdio.h>\n#include <openssl/crypto.h>\nint main(){puts(OpenSSL_version(0));}" >a.c; gcc a.c $(pkg-config --cflags --libs openssl) -o a && ./a && ! ldd a | grep -v nix-ld | grep -q nothing && ! strings a | grep -q "^/nix/store.*/lib$"'
t node_path 5 'node -p process.execPath | grep -vq /nix/store'; t py_path 5 'python3 -c "import sys;print(sys.executable)" | grep -vq /nix/store'
t cron_runs 140 'echo "* * * * * touch ~/cron-ran" | crontab -; for i in $(seq 130); do [ -e ~/cron-ran ] && exit 0; sleep 1; done; exit 1'; }
$1
