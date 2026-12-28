#!/bin/bash
# apt as agents use it. Each package must be usable afterwards, not only "installed".
t(){ local n=$1 s=$SECONDS; shift; if out=$(bash -c "$1" 2>&1); then echo "ok   $n ($((SECONDS-s))s)"; else echo "FAIL $n ($((SECONDS-s))s): $(tail -n3 <<<"$out" | tr '\n' ' ' | cut -c1-300)"; fi; }
case $1 in
a) t "unknown name fails" '! sudo apt-get install -y libsomething-that-does-not-exist 2>/tmp/e; grep -q "Unable to locate package libsomething" /tmp/e'
   t "libvips-dev compiles" 'sudo apt-get update && sudo apt-get install -y libvips-dev && printf "#include <vips/vips.h>\nint main(){return VIPS_INIT(\"x\");}" > /tmp/v.c && gcc /tmp/v.c -o /tmp/v $(pkg-config --cflags --libs vips) && /tmp/v'
   t "golang-go" 'sudo apt install -y golang-go && cd $(mktemp -d) && printf "package main\nfunc main(){println(1)}" > m.go && go run m.go'
   t "imagemagick" 'sudo apt-get -y install imagemagick && convert -size 9x9 xc:red /tmp/r.png && identify /tmp/r.png';;
b) t "postgres" 'sudo apt-get install -y postgresql && sudo -u postgres psql -c "create table t(a int)" && psql -c "select 1" && systemctl is-active postgresql && sudo systemctl restart postgresql && sleep 1 && psql -c "select 1"'
   t "redis" 'sudo apt-get install -y redis-server && sleep 1 && redis-cli ping | grep PONG && sudo service redis-server status'
   t "nginx" 'sudo apt-get install -y nginx && echo hi | sudo tee /var/www/html/index.html && printf "server { listen 8088; root /var/www/html; }" | sudo tee /etc/nginx/sites-available/a && sudo ln -s /etc/nginx/sites-available/a /etc/nginx/sites-enabled/ && sudo nginx -t && sudo systemctl reload nginx || sudo systemctl restart nginx; sleep 1; curl -s localhost:8088 | grep hi'
   t "mariadb" 'sudo apt-get install -y mariadb-server && sudo mysql -e "create database d; show databases" | grep d';;
c) t "own unit in /etc/systemd/system" 'printf "[Unit]\nDescription=x\n[Service]\nUser=root\nExecStart=/usr/bin/python3 -m http.server 8077\n[Install]\nWantedBy=multi-user.target\n" | sudo tee /etc/systemd/system/web.service && sudo systemctl daemon-reload && sudo systemctl enable --now web && sleep 1 && curl -s localhost:8077 >/dev/null && systemctl status web | grep running'
   t "deb from Ubuntu" 'sudo apt-get install -y netcat-traditional xkb-data && dpkg -s netcat-traditional && /usr/bin/nc.traditional -h 2>&1 | grep -i listen && sudo apt-get install -y tigervnc-standalone-server && Xvnc -version 2>&1 | grep -i tigervnc'
   t "python3 module" 'sudo apt-get install -y python3-yaml python3-pil && python3 -c "import yaml, PIL"'
   t "vendor .deb file" 'cd /tmp && curl -fsSLO https://github.com/cli/cli/releases/download/v2.60.0/gh_2.60.0_linux_amd64.deb && sudo dpkg -i gh_2.60.0_linux_amd64.deb && dpkg -s gh | grep installed'
   t "vendor repository lines" 'curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo tee /etc/apt/keyrings/docker.asc >/dev/null && echo "deb x" | sudo tee /etc/apt/sources.list.d/docker.list && sudo apt-get update && sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin && docker --version';;
d) t "x tools" 'sudo apt-get install -y xvfb x11-utils xdotool imagemagick && (Xvfb :77 >/dev/null 2>&1 & sleep 2; DISPLAY=:77 xdpyinfo | grep dimensions && DISPLAY=:77 xdotool getmouselocation; kill %1)'
   t "missing command arrives" 'cowsay hi && dot -V && pdftotext -v'
   t "ffmpeg" 'sudo apt-get install -y ffmpeg && ffmpeg -version | head -1'
   t "remove" 'sudo apt-get install -y sl; command -v sl && sudo apt-get remove -y sl && ! ls /usr/bin/sl'
   t "hosts and /opt" 'echo "127.0.0.1 my.test" | sudo tee -a /etc/hosts && getent hosts my.test && sudo mkdir -p /opt/x && sudo chown $USER:$USER /opt/x && touch /opt/x/y'
   t "write to /usr/local" 'printf "#!/bin/sh\necho hey" | sudo tee /usr/local/bin/hey && sudo chmod +x /usr/local/bin/hey && hey';;
esac
