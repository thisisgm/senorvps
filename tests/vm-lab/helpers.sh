#!/bin/sh
# runs in nixstead-nix: release server, backup server, private network (headscale) and a "laptop" on it
export NIX_CONFIG="experimental-features = nix-command flakes"; mkdir -p /hs /ts /s/backup /opt
b(){ nix build --no-link --print-out-paths nixpkgs#$1 2>/dev/null | head -1; }
ln -sfn "$(b restic-rest-server)" /opt/rest; ln -sfn "$(b headscale)" /opt/hs; ln -sfn "$(b tailscale)" /opt/ts; ln -sfn "$(b python3)" /opt/py; ln -sfn "$(b miniserve)" /opt/web
nohup /opt/web/bin/miniserve -p 8099 -i 0.0.0.0 /s/pub > /s/run/http.log 2>&1 &
nohup /opt/rest/bin/rest-server --no-auth --listen 0.0.0.0:8098 --path /s/backup > /s/run/rest.log 2>&1 &
[ -f /hs/config.yaml ] || cat > /hs/config.yaml <<'Y'
server_url: http://10.0.2.2:8085
listen_addr: 0.0.0.0:8085
metrics_listen_addr: 127.0.0.1:9095
grpc_listen_addr: 127.0.0.1:50443
noise: {private_key_path: /hs/noise.key}
prefixes: {v4: 100.64.0.0/10, v6: "fd7a:115c:a1e0::/48", allocation: sequential}
derp: {server: {enabled: false}, urls: ["https://controlplane.tailscale.com/derpmap/default"], auto_update_enabled: false}
database: {type: sqlite, sqlite: {path: /hs/db.sqlite}}
dns: {magic_dns: false, base_domain: spike.internal, override_local_dns: false, nameservers: {global: []}}
unix_socket: /hs/hs.sock
unix_socket_permission: "0770"
Y
nohup /opt/hs/bin/headscale serve -c /hs/config.yaml > /s/run/hs.log 2>&1 &
sleep 5; /opt/hs/bin/headscale -c /hs/config.yaml users create spike >/dev/null 2>&1
/opt/hs/bin/headscale -c /hs/config.yaml preauthkeys create --user 1 --reusable --expiration 72h 2>/dev/null | tail -1 > /s/run/hskey
nohup /opt/ts/bin/tailscaled --tun=userspace-networking --statedir=/ts --socket=/ts/sock > /s/run/ts.log 2>&1 &
sleep 2; timeout 25 /opt/ts/bin/tailscale --socket=/ts/sock up --login-server=http://127.0.0.1:8085 --auth-key="$(cat /s/run/hskey)" --hostname=laptop
/opt/ts/bin/tailscale --socket=/ts/sock status; for p in 8099/ 8098/ 8085/health; do curl -s -o /dev/null -w "$p %{http_code}\n" http://127.0.0.1:$p; done
