#!/bin/bash
# yq-same.sh <yq> <rival command>: do both give the same output, exit code and edited file for what agents commonly do?
A=$1; B=$2; W=$(mktemp -d); cd "$W" || exit 1
cat > a.yaml <<'Y'
# service list
version: "3.9"   # keep me
services:
  web: {image: "nginx:1.27", ports: ["80:80", "443:443"]}
  db:
    image: postgres:17
    environment: &env
      USER: admin
      PASS: "0123"
  job:
    environment: *env
    replicas: 2
empty: null
on: yes
text: |
  line one
  line two
Y
printf 'a: 1\n---\na: 2\n' > m.yaml; echo '{"x":[1,2,{"y":"z"}]}' > j.json; n=0; s=0
t(){ n=$((n+1)); cp a.yaml ea.yaml; ra=$(eval "$A $1" 2>/dev/null; echo "rc $?"); fa=$(cat ea.yaml); cp a.yaml ea.yaml; rb=$(eval "$B $1" 2>/dev/null; echo "rc $?"); fb=$(cat ea.yaml); if [ "$ra$fa" = "$rb$fb" ]; then s=$((s+1)); else echo "differs: $1"; fi; }
while read -r l; do t "$l"; done <<'L'
'.version' a.yaml
'.services.web.image' a.yaml
'.services | keys' a.yaml
'.services[].image' a.yaml
'.services.web.ports[0]' a.yaml
'.services.db' a.yaml
'.' a.yaml
'.text' a.yaml
'.on' a.yaml
'.missing' a.yaml
'.services.job.environment.PASS' a.yaml
-o=json '.services.web' a.yaml
-o=json -I=0 '.services.db' a.yaml
-p=json -P '.' j.json
'.a' m.yaml
'select(di == 1) | .a' m.yaml
'.services | length' a.yaml
'.services | to_entries | .[].key' a.yaml
'.services.db.environment | has("USER")' a.yaml
-e '.missing' a.yaml
-i '.services.db.image = "postgres:18"' ea.yaml
-i '.services.web.ports += ["8080:8080"]' ea.yaml
-i 'del(.empty)' ea.yaml
-i '.new.deep.key = 5' ea.yaml
'.services.db.image | sub("17", "18")' a.yaml
eval-all 'select(fi == 0) * select(fi == 1)' a.yaml m.yaml
-r '.version' a.yaml
'explode(.) | .services.job' a.yaml
L
echo "$s of $n the same"
