#!/usr/bin/env bash
# Leave this command running in the background. Its first nonempty result resumes the caller.
#
# Usage: minibox-listen --session-id ID [--url URL] [--timeout-s N] [--until EPOCH] [--key-file PATH]
#                       [--parent-pid PID]
#
# The session key comes from $MINIBOX_SESSION_KEY or from --key-file (a file only you can
# read, mode 0600 or 0400). It is sent as the X-MiniBox-Session-Key header through curl's
# stdin, so it never appears in any process's arguments.
#
# Exit codes
#   0    a reply or question arrived; the server's JSON is on stdout
#   2    usage error
#   22   the server refused the request (HTTP 4xx/5xx, for example a wrong session key)
#   69   the parent process (or --parent-pid) is gone, so nobody is left to resume
#   75   superseded: a newer listener or a newer wait took over this session (quiet)
#   78   the key file is missing, a link, not yours, or readable by others
#   124  --timeout-s or --until passed without a reply
#   other  curl's own exit code for an error that retrying cannot fix
#
# Curl exit codes 7, 28, 52 and 56 (server down, restarting or slow) are retried with
# backoff (1, 2, 4, 8, 16, then 30 s) until a reply, the deadline or the parent's exit.
# One listener runs per session: a second one for the same session replaces the first.
set -u
umask 077

url=${MINIBOX_URL:-http://127.0.0.1:4789}
timeout=0
until_epoch=0
session=
key_file=
watch_pid=0
run_dir=${MINIBOX_RUN_DIR:-${HOME:-}/.minibox/run}

usage() {
    echo "Usage: $0 --session-id ID [--url URL] [--timeout-s N] [--until EPOCH] [--key-file PATH] [--parent-pid PID]" >&2
    exit 2
}
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || usage
    case "$1" in
        --session-id) session=$2 ;;
        --url) url=$2 ;;
        --timeout-s) timeout=$2 ;;
        --until) until_epoch=$2 ;;
        --key-file) key_file=$2 ;;
        --parent-pid) watch_pid=$2 ;;
        *) usage ;;
    esac
    shift 2
done
[[ $session =~ ^[a-zA-Z0-9._-]{1,128}$ && $timeout =~ ^(0|[1-9][0-9]*)$ && $until_epoch =~ ^(0|[1-9][0-9]*)$ && $watch_pid =~ ^(0|[1-9][0-9]*)$ ]] || usage
[[ $url =~ ^https?://[^[:space:]]+$ ]] || usage
url=${url%/}

# The key never goes on argv: environment first, then a private file.
key=${MINIBOX_SESSION_KEY:-}
if [[ -z $key && -n $key_file ]]; then
    if [[ -L $key_file || ! -f $key_file || ! -O $key_file ]]; then
        echo "minibox-listen: key file must be a regular file you own: $key_file" >&2
        exit 78
    fi
    mode=$(stat -f '%Lp' "$key_file" 2>/dev/null) || mode=
    if [[ $mode != 600 && $mode != 400 ]]; then
        echo "minibox-listen: key file must be mode 0600, found ${mode:-unknown}: $key_file" >&2
        exit 78
    fi
    IFS= read -r key <"$key_file" || [[ -n $key ]] || key=
    key=${key//[[:space:]]/}
    if [[ -z $key ]]; then
        echo "minibox-listen: key file is empty: $key_file" >&2
        exit 78
    fi
fi
if [[ -n $key ]] && [[ ! $key =~ ^[A-Za-z0-9._~+/=-]+$ || ${#key} -gt 512 ]]; then
    echo "minibox-listen: session key has unexpected characters" >&2
    exit 78
fi

# A deadline in epoch seconds, from --until and --timeout-s, whichever comes first.
start=$(date +%s)
deadline=0
if (( timeout )); then deadline=$((start + timeout)); fi
if (( until_epoch )) && (( deadline == 0 || until_epoch < deadline )); then deadline=$until_epoch; fi
if (( deadline )) && (( $(date +%s) >= deadline )); then exit 124; fi

parent=$PPID
self=$$
mkdir -p "$run_dir" 2>/dev/null && chmod 700 "$run_dir" 2>/dev/null
pidfile=$run_dir/listen-$session.pid
out=$run_dir/.listen-$session.$self.out
curl_pid=
watchdog_pid=
sleep_pid=

owns_pidfile() {
    local current=
    [[ -f $pidfile ]] && IFS= read -r current <"$pidfile"
    [[ $current == "$self" ]]
}

cleanup() {
    [[ -n $curl_pid ]] && kill "$curl_pid" 2>/dev/null && wait "$curl_pid" 2>/dev/null
    [[ -n $sleep_pid ]] && kill "$sleep_pid" 2>/dev/null && wait "$sleep_pid" 2>/dev/null
    [[ -n $watchdog_pid ]] && kill "$watchdog_pid" 2>/dev/null
    rm -f "$out"
    if owns_pidfile; then rm -f "$pidfile"; fi
}
finish() {
    local code=$1
    trap - EXIT TERM INT HUP
    cleanup
    exit "$code"
}
trap 'finish $?' EXIT
# A replacement listener, the server's supersede, or the user stopping us: leave quietly.
trap 'finish 75' TERM
trap 'finish 130' INT
trap 'finish 69' HUP

# Take the session first, then tell an older listener for the same session to leave. Only a
# process whose command line is this script with this session id is signalled, so a recycled
# pid is never touched. The older one also sees the pidfile change and leaves by itself.
old=
[[ -f $pidfile ]] && IFS= read -r old <"$pidfile"
printf '%s\n' "$self" >"$pidfile.$self" && mv -f "$pidfile.$self" "$pidfile"
owns_pidfile || exit 75
if [[ $old =~ ^[0-9]+$ && $old != "$self" ]] && kill -0 "$old" 2>/dev/null; then
    command=$(ps -p "$old" -o command= 2>/dev/null) || command=
    if [[ $command == *minibox-listen* && $command == *"--session-id $session"* ]]; then
        kill -TERM "$old" 2>/dev/null
    fi
fi

# Exit when the parent, or the process named by --parent-pid (a hook passes its host), goes
# away. Checked twice a second so an orphan never lingers.
(
    while kill -0 "$self" 2>/dev/null; do
        if ! kill -0 "$parent" 2>/dev/null || { [[ $watch_pid != 0 ]] && ! kill -0 "$watch_pid" 2>/dev/null; }; then
            kill -HUP "$self" 2>/dev/null
            exit 0
        fi
        sleep 0.5
    done
) </dev/null >/dev/null 2>&1 &
watchdog_pid=$!
disown "$watchdog_pid" 2>/dev/null

pause() {
    sleep "$1" </dev/null >/dev/null 2>&1 &
    sleep_pid=$!
    wait "$sleep_pid" 2>/dev/null
    sleep_pid=
}

backoff=1
while :; do
    owns_pidfile || exit 75
    wait_s=55
    max_s=60
    if (( deadline )); then
        remaining=$((deadline - $(date +%s)))
        (( remaining > 0 )) || exit 124
        if (( remaining < wait_s )); then wait_s=$remaining; fi
        if (( remaining < max_s )); then max_s=$remaining; fi
    fi
    if [[ -n $key ]]; then
        printf 'X-MiniBox-Session-Key: %s\n' "$key" | curl -q -fsS --connect-timeout 3 --max-time "$max_s" \
            -H @- --get "$url/api/inbox/wait" \
            --data-urlencode "session_id=$session" --data-urlencode "wait_ms=$((wait_s * 1000))" >"$out" &
    else
        curl -q -fsS --connect-timeout 3 --max-time "$max_s" --get "$url/api/inbox/wait" \
            --data-urlencode "session_id=$session" --data-urlencode "wait_ms=$((wait_s * 1000))" </dev/null >"$out" &
    fi
    curl_pid=$!
    code=0
    wait "$curl_pid" || code=$?
    curl_pid=
    case $code in
        0) ;;
        7|28|52|56)
            if (( deadline )) && (( $(date +%s) >= deadline )); then exit 124; fi
            delay=$backoff
            if (( deadline )); then
                remaining=$((deadline - $(date +%s)))
                if (( remaining < delay )); then delay=$remaining; fi
            fi
            (( delay > 0 )) && pause "$delay"
            backoff=$((backoff * 2))
            (( backoff > 30 )) && backoff=30
            continue
            ;;
        *) exit "$code" ;;
    esac
    backoff=1
    reply=$(cat "$out")
    if [[ $reply =~ \"superseded\"[[:space:]]*:[[:space:]]*true ]]; then
        exit 75
    fi
    if [[ $reply =~ \"timed_out\"[[:space:]]*:[[:space:]]*false ]]; then
        printf '%s\n' "$reply"
        exit 0
    fi
    [[ $reply =~ \"timed_out\"[[:space:]]*:[[:space:]]*true ]] || exit 1
done
