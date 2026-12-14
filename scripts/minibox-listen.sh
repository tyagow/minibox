#!/usr/bin/env bash
# Leave this command running in the background. Its first nonempty result resumes the caller.
set -eu
url=http://127.0.0.1:4789
timeout=0
session=
usage() {
    echo "Usage: $0 --session-id ID [--url URL] [--timeout-s N]" >&2
    exit 2
}
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || usage
    case "$1" in
        --session-id) session=$2 ;;
        --url) url=$2 ;;
        --timeout-s) timeout=$2 ;;
        *) usage ;;
    esac
    shift 2
done
[[ $session =~ ^[a-zA-Z0-9._-]{1,128}$ && $timeout =~ ^(0|[1-9][0-9]*)$ ]] || usage
SECONDS=0
while :; do
    wait_s=55
    max_s=60
    if (( timeout )); then
        remaining=$((timeout - SECONDS))
        (( remaining > 0 )) || exit 124
        if (( remaining < wait_s )); then wait_s=$remaining; fi
        if (( remaining < max_s )); then max_s=$remaining; fi
    fi
    reply=$(curl -q -fsS --max-time "$max_s" --get "$url/api/inbox/wait" \
        --data-urlencode "session_id=$session" --data-urlencode "wait_ms=$((wait_s * 1000))") || {
        code=$?
        if (( code == 28 && timeout && SECONDS >= timeout )); then exit 124; fi
        exit "$code"
    }
    if [[ $reply =~ \"timed_out\"[[:space:]]*:[[:space:]]*false ]]; then
        printf '%s\n' "$reply"
        exit 0
    fi
    [[ $reply =~ \"timed_out\"[[:space:]]*:[[:space:]]*true ]] || exit 1
done
