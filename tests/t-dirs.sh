#!/bin/bash
apt-get install -y pipewire | tail -1; echo rc=$?; ls -l /usr/lib/systemd/user | head -4; command -v pipewire && pipewire --version | head -2; systemctl --user daemon-reload && echo reload ok; touch /run/current-system/sw/x 2>/dev/null && echo PROBLEM || echo system untouched
