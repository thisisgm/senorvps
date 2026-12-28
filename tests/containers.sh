#!/bin/bash
# containers.sh start|check: run as the agent in two separate sessions. A container must keep its network, port and data after the session that started it has ended.
W=~/containers-test; ok(){ if timeout 60 bash -c "$2" >/tmp/ct.out 2>&1; then echo "ok   $1"; else echo "FAIL $1: $(tail -n1 /tmp/ct.out | cut -c1-150)"; fi; }
im=docker.io/library/alpine:3.21
case $1 in
start) mkdir -p $W; cd "$W" || exit; for c in ct-net ct-port; do docker rm -f -t 0 $c >/dev/null 2>&1; done; echo hello > index.html
  ok "start with network" "docker run -d --name ct-net $im sleep 3600 && docker exec ct-net wget -qO- -T 8 https://example.com | grep -qi example"
  ok "start with port and relative folder" "cd $W && docker run -d --name ct-port -p 8491:80 -v ./:/www:ro $im busybox-extras 2>/dev/null; docker rm -f ct-port >/dev/null; docker run -d --name ct-port -p 8491:80 -v ./:/usr/share/nginx/html:ro docker.io/library/nginx:alpine && sleep 1 && curl -fsS localhost:8491 | grep -q hello"
  ok "exit code" "docker run --rm $im sh -c 'exit 7'; [ \$? = 7 ]"; ok "input through a pipe" "[ \"\$(echo abc | docker run --rm -i $im cat)\" = abc ]"
  ok "build" "cd $W && printf 'FROM $im\nRUN apk add --no-cache curl\nCOPY index.html /x\n' > Dockerfile && docker build -q -t ct-img . && [ \"\$(docker run --rm ct-img cat /x)\" = hello ]"
  ok "files belong to the agent" "docker run --rm -v $W:/w $im touch /w/new && [ \"\$(stat -c %U $W/new)\" = agent ]"
  ok "compose" "mkdir -p $W/c && cd $W/c && printf 'services:\n  a:\n    image: docker.io/library/redis:alpine\n  b:\n    image: docker.io/library/redis:alpine\n    command: sh -c \"sleep 2; redis-cli -h a ping; sleep 3600\"\n' > compose.yaml && docker compose up -d && sleep 4 && docker compose logs b | grep PONG"
  ok "copy in and out" "cd $W && echo in > f && docker cp f ct-net:/f && docker cp ct-net:/f g && grep -q in g"; ok "terminal" "script -qec 'docker exec -it ct-net sh -c \"test -t 0 && echo tty\"' /dev/null | grep -q tty"
  ok "logs, inspect, list, stats, top" "docker logs ct-port 2>&1 | grep -q start && [ \"\$(docker inspect -f '{{.State.Running}}' ct-net)\" = true ] && docker ps --format json | grep -q ct-net && docker stats --no-stream ct-net | grep -q ct-net && docker top ct-net | grep -q sleep"
  ok "network and volume" "docker network create ct-n && docker volume create ct-v && docker run --rm --network ct-n -v ct-v:/v $im sh -c 'echo 1 > /v/a' && docker run --rm -v ct-v:/v $im cat /v/a | grep -q 1; r=\$?; docker network rm ct-n; docker volume rm ct-v; exit \$r"
  ok "save and load, tag" "cd $W && docker save $im -o i.tar && docker load -i i.tar && docker tag $im ct-tag && docker rmi ct-tag"
  ok "build with secret, target, argument" "cd $W && echo s3 > sec && printf 'FROM $im AS a\nARG X\nRUN --mount=type=secret,id=q cat /run/secrets/q > /q; echo \$X >> /q\nFROM $im AS z\nRUN false\n' > D2 && docker build -q -f D2 --target a --build-arg X=9 --secret id=q,src=sec -t ct-s . && docker run --rm ct-s cat /q | paste -sd- | grep -q s3-9"
  ok "buildx build" "cd $W && docker buildx build -q -t ct-x . >/dev/null"; ok "limits" "docker run --rm -m 64m --cpus 0.5 $im cat /sys/fs/cgroup/memory.max | grep -q 67108864"
  ok "file watch and signals" "docker run -d --name ct-sig $im sh -c 'trap \"echo bye; exit 0\" TERM; while :; do sleep 0.1; done' && docker stop -t 3 ct-sig && docker logs ct-sig | grep -q bye; r=\$?; docker rm -f ct-sig; exit \$r"
  ok "leading options" "podman --version && docker --version && podman --log-level error ps && podman --root $W/r --runroot $W/rr ps && podman unshare rm -rf $W/r $W/rr"; ok "as root" "sudo podman ps && sudo docker ps"
  ok "podman unshare" "podman unshare id -u | grep -qx 0"; ok "restart policy, health" "docker run -d --name ct-h --restart unless-stopped --health-cmd true --health-interval 1s $im sleep 60 && sleep 3 && docker inspect -f '{{.State.Health.Status}}' ct-h | grep -q healthy; r=\$?; docker rm -f -t 0 ct-h; exit \$r";;
check) ok "network still there" "docker exec ct-net wget -qO- -T 8 https://example.com | grep -qi example"; ok "port still open" "curl -fsS -m 5 localhost:8491 | grep -q hello"
  ok "compose names still found" "cd $W/c && docker compose exec -T b redis-cli -h a ping | grep PONG";;
esac
