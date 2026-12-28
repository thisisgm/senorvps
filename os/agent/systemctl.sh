# systemctl for an account without root: a service of the agent is found without --user, as on an ordinary server
real=/run/current-system/sw/bin/systemctl; verb=""; units=()
for a in "$@"; do case $a in --user | --system | --global) exec $real "$@" ;; -*) ;; *) if [ -z "$verb" ]; then verb=$a; else units+=("$a"); fi ;; esac; done
case $verb in daemon-reload | reset-failed | "") exec $real --user "$@" ;; esac
[ ${#units[@]} -gt 0 ] || exec $real "$@"
for u in "${units[@]}"; do [ -n "$($real --user list-unit-files --no-legend "$u" "$u.service" 2>/dev/null)" ] || exec $real "$@"; done
exec $real --user "$@"
