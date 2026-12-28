# sudo for an account without root: runs the command as the agent. The agent owns its /usr, /opt, /srv and /etc/hosts,
# so what install scripts do there works. People in wheel get the real sudo.
case " $(id -Gn) " in *" wheel "*) exec /run/wrappers/bin/sudo "$@" ;; esac
shell=0
while [ $# -gt 0 ]; do case $1 in
  --) shift; break ;;
  -u | --user) [ "$2" = postgres ] && export PGUSER=postgres; shift 2 ;;
  -u*) [ "$1" = -upostgres ] && export PGUSER=postgres; shift ;;
  -g | -p | -C | -h | -D | -R | -T) shift 2 ;;
  -i | -s) shell=1; shift ;;
  -*) shift ;;
  *=*) export "${1?}"; shift ;;
  *) break ;;
esac; done
if [ $# = 0 ]; then [ $shell = 1 ] && exec bash; exit 0; fi
case $1 in mysql | mariadb | mysqladmin | mysqldump) c=$1; shift; set -- "$c" --user=root "$@" ;; esac
exec "$@"
