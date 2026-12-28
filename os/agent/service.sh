# service NAME start|stop|restart|status
[ $# -ge 2 ] || { echo "Usage: service NAME ACTION" >&2; exit 1; }
exec systemctl "$2" "$1"
