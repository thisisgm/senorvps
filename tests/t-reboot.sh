#!/bin/bash
# as root: does a service that the agent installed come back when its session starts again, as after a reboot?
as(){ runuser -u agent -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemd-run --user --wait --pipe --quiet bash -lc "$1" 2>&1; }
as 'printf "[Service]\nUser=root\nExecStart=/usr/bin/sleep 9999\n[Install]\nWantedBy=multi-user.target\n" | sudo tee /etc/systemd/system/web.service >/dev/null; sudo systemctl enable --now web; apt-get install -y -qq redis-server; systemctl is-active web redis-server'
systemctl restart user@1000; for i in 1 2 3 4 5 6; do sleep 2; r=$(as 'systemctl is-active web redis-server multi-user.target default.target t3code' | tr '\n' ' '); echo "$((i*2))s: $r"; done
as 'journalctl --user -u web -n 5 --no-pager; systemctl --user list-dependencies default.target | head -20; ls -la ~/.config/systemd/user/'
