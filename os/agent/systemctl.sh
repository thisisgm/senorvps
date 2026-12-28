# systemctl for an account without root: a service of the agent is found without --user, as on an ordinary server
real=/run/current-system/sw/bin/systemctl; verb=""; units=(); args=("$@")
while [ $# -gt 0 ]; do
  case $1 in
    --user | --system | --global) exec "$real" "${args[@]}" ;;
    -n | -o | -p | -t | -H | -M | -s | --lines | --output | --property | --type | --state | --host | --machine | --signal | --kill-whom | --root | --job-mode | --after | --before)
      if [ $# -ge 2 ]; then shift; fi
      shift ;;
    -*) shift ;;
    *) if [ -z "$verb" ]; then verb=$1; else units+=("$1"); fi; shift ;;
  esac
done
case $verb in daemon-reload | reset-failed | "") exec "$real" --user "${args[@]}" ;; esac
[ ${#units[@]} -gt 0 ] || exec "$real" "${args[@]}"
for u in "${units[@]}"; do [ -n "$($real --user list-unit-files --no-legend "$u" "$u.service" 2>/dev/null)" ] || exec "$real" "${args[@]}"; done
exec "$real" --user "${args[@]}"
