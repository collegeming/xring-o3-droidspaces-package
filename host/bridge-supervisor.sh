#!/system/bin/sh
# Supervise the XRING-O3 MaliBridge host server.
#
# vkbridge-server exits when its parent exits, so this shell stays attached:
# it owns server.pid, waits for the sockets, drops oom_score_adj to 0 and
# reaps the server. start-bridge.sh launches it with setsid; do not run it in
# the foreground of an interactive shell unless you want it to block.
#
# The server is restarted with backoff if it exits unexpectedly. A bridge
# crash used to leave the whole desktop without GPU until a manual restart;
# the supervisor now rebuilds the sockets and starts a fresh server.
# Configuration: environment > $SRV/host.env > defaults (see host.env.example).

set -u

SELF_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
ENV_SRV=${SRV:-/data/local/tmp/xring-o3-host}
: "${HOST_ENV:=$ENV_SRV/host.env}"
if [ ! -r "$HOST_ENV" ] && [ -r "$SELF_DIR/host.env" ]; then
    HOST_ENV=$SELF_DIR/host.env
fi

load_key() {
    _key=$1
    eval "_current=\${$_key-}"
    [ -n "$_current" ] && return 0
    [ -r "$HOST_ENV" ] || return 0
    _value=$(sed -n "s/^[[:space:]]*$_key[[:space:]]*=[[:space:]]*//p" "$HOST_ENV" 2>/dev/null | tail -n 1 | tr -d '\r')
    _value=${_value#\"}; _value=${_value%\"}
    _value=${_value#\'}; _value=${_value%\'}
    [ -n "$_value" ] && eval "$_key=\$_value"
    return 0
}

for _key in CTR ROOTFS SRV BUDGET_TOTAL_MB BUDGET_PID_MB BUDGET_FLOOR_MB \
            MAP_LIMIT CONTROL_UIDS SOCK_DIR SERVER BUDGET_CONF MEM_STATS; do
    load_key "$_key"
done

: "${CTR:=archniri}"
: "${SRV:=/data/local/tmp/xring-o3-host}"
: "${ROOTFS:=/data/local/Droidspaces/Containers/$CTR/rootfs}"
: "${BUDGET_TOTAL_MB:=6144}"
: "${BUDGET_PID_MB:=3072}"
: "${BUDGET_FLOOR_MB:=2048}"
: "${MAP_LIMIT:=60000}"
: "${CONTROL_UIDS:=1000}"
: "${MEM_STATS:=1}"
: "${SOCK_DIR:=$ROOTFS/opt/mb-sock}"
: "${SERVER:=$SRV/mbsrv/vkbridge-server}"
: "${BUDGET_CONF:=$SOCK_DIR/budget.conf}"

MALI_SOCK=$SOCK_DIR/mali.sock
CONTROL_SOCK=$SOCK_DIR/control.sock
LOG=$SOCK_DIR/server.log
STDOUT=$SOCK_DIR/stdout.log

die() { printf '[bridge-supervisor] 错误: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "需要 root。"
[ -x "$SERVER" ] || die "缺少可执行文件 $SERVER。"

[ -d "$SOCK_DIR" ] || mkdir -p "$SOCK_DIR" || die "无法创建 $SOCK_DIR"
chmod 0777 "$SOCK_DIR" 2>/dev/null || true

: "${VKBRIDGE_CONTROL_CONF:=$BUDGET_CONF}"
: "${VKBRIDGE_CONTROL_SOCK:=$CONTROL_SOCK}"
: "${VKBRIDGE_CONTROL_UIDS:=$CONTROL_UIDS}"
: "${VKBRIDGE_MEM_BUDGET_TOTAL_MB:=$BUDGET_TOTAL_MB}"
: "${VKBRIDGE_MEM_BUDGET_PID_MB:=$BUDGET_PID_MB}"
: "${VKBRIDGE_MEM_MIN_AVAIL_MB:=$BUDGET_FLOOR_MB}"
: "${VKBRIDGE_MAP_LIMIT:=$MAP_LIMIT}"
: "${VKBRIDGE_MEM_STATS:=$MEM_STATS}"
export VKBRIDGE_CONTROL_CONF VKBRIDGE_CONTROL_SOCK VKBRIDGE_CONTROL_UIDS
export VKBRIDGE_MEM_BUDGET_TOTAL_MB VKBRIDGE_MEM_BUDGET_PID_MB
export VKBRIDGE_MEM_MIN_AVAIL_MB VKBRIDGE_MAP_LIMIT VKBRIDGE_MEM_STATS

stopping=0
P=
ALIAS_WATCH_PID=
cleanup() {
    if [ -n "${ALIAS_WATCH_PID:-}" ]; then
        kill "$ALIAS_WATCH_PID" 2>/dev/null || true
        wait "$ALIAS_WATCH_PID" 2>/dev/null || true
        ALIAS_WATCH_PID=
    fi
    rm -f "$MALI_SOCK" "$CONTROL_SOCK" 2>/dev/null || true
}
on_stop() {
    stopping=1
    if [ -n "${P:-}" ]; then
        kill -TERM "$P" 2>/dev/null || true
        wait "$P" 2>/dev/null || true
    fi
    cleanup
    exit 0
}
trap on_stop TERM INT

# Only the shared host supervisor coordinates peer containers. Droidspaces
# creates/removes anland-*.sock on container start/stop; inotifyd wakes us on
# those events, so there is no periodic polling. One initial reconcile covers
# containers that were already running before the bridge started.
if [ "$SRV" = "/data/local/tmp/xring-o3-host" ] && [ -x "$SELF_DIR/bridge-reconcile.sh" ]; then
    if [ -x "$SELF_DIR/bridge-event.sh" ] && command -v inotifyd >/dev/null 2>&1; then
        # bridge-event.sh runs bridge-reconcile.sh; keep the shared supervisor's
        # own container out of the reconcile pass.
        SKIP_CTR="$CTR" inotifyd "$SELF_DIR/bridge-event.sh" /data/local/Droidspaces/Net:nd >/dev/null 2>&1 &
        ALIAS_WATCH_PID=$!
    fi
    SKIP_CTR="$CTR" "$SELF_DIR/bridge-reconcile.sh" >/dev/null 2>&1 &
fi

restarts=0
while [ "$stopping" = 0 ]; do
    # A dead server leaves stale socket inodes behind; remove them before bind.
    rm -f "$MALI_SOCK" "$CONTROL_SOCK"
    started_at=$(date +%s 2>/dev/null || echo 0)
    "$SERVER" --socket "$MALI_SOCK" --log "$LOG" </dev/null >"$STDOUT" 2>&1 &
    P=$!
    echo "$P" > "$SRV/server.pid"

    _n=0
    while [ "$_n" -lt 40 ]; do
        [ -S "$MALI_SOCK" ] && [ -S "$CONTROL_SOCK" ] && break
        _n=$((_n + 1))
        sleep 0.3
    done
    # The server may create both sockets after it has loaded the vendor driver.
    chmod 0666 "$MALI_SOCK" "$CONTROL_SOCK" 2>/dev/null || true
    echo 0 > "/proc/$P/oom_score_adj" 2>/dev/null || true

    wait "$P"
    rc=$?
    [ "$stopping" = 1 ] && break

    ended_at=$(date +%s 2>/dev/null || echo 0)
    if [ "$started_at" -gt 0 ] && [ "$ended_at" -gt 0 ] && [ $((ended_at - started_at)) -ge 60 ]; then
        restarts=0
    fi
    restarts=$((restarts + 1))
    delay=2
    [ "$restarts" -ge 5 ] && delay=10
    [ "$restarts" -ge 10 ] && delay=30
    printf '[bridge-supervisor] server exited rc=%s; restart #%s in %ss\n' "$rc" "$restarts" "$delay" >&2
    sleep "$delay"
done

cleanup
