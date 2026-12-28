# shellcheck shell=bash
# journalctl for an account without root: a service of the agent is found without --user, as on an ordinary server
real=/run/current-system/sw/bin/journalctl
args=()
have_user=0
have_system=0
have_user_flag=0

unit_file() {
  local unit=$1 file template f
  case "$unit" in
    *.service | *.socket | *.timer | *.target | *.path | *.mount | *.slice | *.scope | *.device | *.swap | *.automount) file=$unit ;;
    *) file=$unit.service ;;
  esac
  for f in "$HOME/.config/systemd/user/$file" "/etc/systemd/user/$file"; do
    [ -e "$f" ] && return 0
  done
  case "$file" in
    *@*.*)
      template=${file%%@*}@.${file##*.}
      for f in "$HOME/.config/systemd/user/$template" "/etc/systemd/user/$template"; do
        [ -e "$f" ] && return 0
      done ;;
  esac
  return 1
}

while [ $# -gt 0 ]; do
  if [[ $1 =~ ^-([xefrqakmlbP]+)u(.*)$ ]]; then
    orig=$1
    flags=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
    if [ -z "$rest" ]; then
      if [ $# -ge 2 ]; then
        unit=$2
        if unit_file "$unit"; then
          args+=("-$flags" "--user-unit" "$unit")
          have_user=1
        else
          args+=("$orig" "$unit")
          have_system=1
        fi
        shift 2
      else
        args+=("$orig")
        shift
      fi
    else
      unit=${rest#=}
      if [ -n "$unit" ] && unit_file "$unit"; then
        args+=("-$flags" "--user-unit" "$unit")
        have_user=1
      else
        args+=("$orig")
        have_system=1
      fi
      shift
    fi
    continue
  fi
  case $1 in
    --)
      args+=("$@")
      break ;;
    -u | --unit)
      if [ $# -ge 2 ]; then
        unit=$2
        if unit_file "$unit"; then
          args+=("--user-unit" "$unit")
          have_user=1
        else
          args+=("$1" "$unit")
          have_system=1
        fi
        shift 2
        continue
      fi
      args+=("$1")
      shift
      continue ;;
    --unit=*)
      unit=${1#--unit=}
      if unit_file "$unit"; then
        args+=("--user-unit=$unit")
        have_user=1
      else
        args+=("$1")
        have_system=1
      fi
      shift
      continue ;;
    -u?*)
      unit=${1#-u}
      if unit_file "$unit"; then
        args+=("--user-unit" "$unit")
        have_user=1
      else
        args+=("$1")
        have_system=1
      fi
      shift
      continue ;;
    --user)
      have_user_flag=1
      args+=("$1")
      shift
      continue ;;
    --system)
      have_system=1
      args+=("$1")
      shift
      continue ;;
    *)
      args+=("$1")
      shift
      continue ;;
  esac
done

if [ "$have_user" = 1 ] && [ "$have_system" = 0 ] && [ "$have_user_flag" = 0 ]; then
  args=("--user" "${args[@]}")
fi
exec "$real" "${args[@]}"
