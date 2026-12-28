#!/bin/bash
# In an ubuntu:26.04 container, as root: t3OS 0.0.8 from its own files, package list and tool script. /c/t3os holds its `stick` folder.
set -uo pipefail; export DEBIAN_FRONTEND=noninteractive; s=$SECONDS; k=/c/t3os
yes | unminimize >/dev/null 2>&1
apt-get update -qq; apt-get install -y -qq systemd systemd-sysv dbus-user-session sudo ca-certificates curl gpg locales cron >/dev/null 2>&1
. $k/root/usr/local/lib/t3os/packages.sh; add_github_source; apt-get update -qq
# shellcheck disable=SC2154 # package arrays come from the t3OS packages.sh sourced above
apt-get install -y -o Dpkg::Options::=--force-confdef "${base_packages[@]}" "${screen_packages[@]}" "${electron_packages[@]}" "${rust_packages[@]}" "${browser_packages[@]}" > /c/log-apt 2>&1; echo "packages rc=$? $((SECONDS-s))s"
cp -r $k/root/usr/local/. /usr/local/; mkdir -p /etc/t3os; cp $k/root/etc/t3os/AGENTS.md /etc/t3os/; cp $k/root/etc/security/limits.d/* /etc/security/limits.d/
useradd -m -u 1500 -s /bin/bash t3; echo 't3 ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/t3; mkdir -p /var/lib/systemd/linger; touch /var/lib/systemd/linger/t3
runuser -u t3 -- env -i HOME=/home/t3 USER=t3 SHELL=/bin/bash LANG=C.UTF-8 PATH=/usr/local/bin:/usr/bin:/bin bash $k/install-linux-user.sh > /c/log-user 2>&1; echo "tools rc=$? $((SECONDS-s))s"; grep -E 'MISS|WARN' /c/log-user
echo SETUP-DONE
