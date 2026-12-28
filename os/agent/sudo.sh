# sudo for an account without root: runs the command as the agent. The agent owns its /usr, /opt, /srv and /etc/hosts,
# so what install scripts do there works. People in wheel get the real sudo.
case " $(id -Gn) " in *" wheel "*) exec /run/wrappers/bin/sudo "$@" ;; esac
usage() { echo "usage: sudo [-u user] [-g group] [-i | -s] [-D directory] command [args]"; }
need_arg() { [ "$#" -ge 2 ] || { echo "sudo: option '$1' requires an argument" >&2; exit 1; }; }
shell=0
while [ $# -gt 0 ]; do case $1 in
  --) shift; break ;;
  -h)
    if [ $# -lt 2 ]; then usage; exit 0; fi
    shift 2 ;;
  --help) usage; exit 0 ;;
  -u | --user)
    need_arg "$@"
    [ "$2" = postgres ] && export PGUSER=postgres
    shift 2 ;;
  -u*) [ "$1" = -upostgres ] && export PGUSER=postgres; shift ;;
  -g | --group | -p | --prompt | -C | --close-from | -T | --command-timeout | -U | --other-user | -r | --role | -t | --type | -D | --chdir | -R | --chroot | --host)
    need_arg "$@"
    shift 2 ;;
  -i | -s | --login | --shell) shell=1; shift ;;
  -*) shift ;;
  *=*) export "${1?}"; shift ;;
  *) break ;;
esac; done
if [ $# = 0 ]; then [ $shell = 1 ] && exec bash; exit 0; fi
case $1 in mysql | mariadb | mysqladmin | mysqldump) c=$1; shift; set -- "$c" --user=root "$@" ;; esac
exec "$@"
