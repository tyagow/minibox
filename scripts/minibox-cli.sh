#!/bin/bash
set -euo pipefail

exec python3 - "$@" <<'PY'
"""Terminal client for MiniBox Ticker's REST API."""
import argparse
import json
import os
import subprocess
import sys
import time
import uuid
from urllib.parse import quote

parser = argparse.ArgumentParser(
    prog="minibox-cli.sh",
    description="MiniBox 2-Way · post updates, request decisions and read replies.",
    epilog="MINIBOX_URL defaults to http://127.0.0.1:4789. Set MINIBOX_TOKEN for Bearer auth. "
           "verify requires a local authenticated connection. Silence never means approval.")
commands = parser.add_subparsers(dest="command", required=True)
commands.add_parser("health", help="check the MCP service and version")
commands.add_parser("verify", help="verify the nonce and persistent inbox")
post = commands.add_parser("post", help="publish an update")
ask = commands.add_parser("ask", help="ask for a decision with complete evidence")
for command in (post, ask):
    command.add_argument("--title", required=True)
    command.add_argument("--source", default="MiniBox CLI")
post.add_argument("--body", required=True)
post.add_argument("--full-content")
post.add_argument("--urgent", action="store_true")
ask.add_argument("--evidence", required=True, help="complete changes, risks and verification")
ask.add_argument("--template", choices=["approval", "quick_choice", "input_request"], default="approval")
ask.add_argument("--wait", type=int, default=120, metavar="SECONDS", help="wait for a reply (default: 120 seconds, 0 for async)")
inbox = commands.add_parser("inbox", help="list human replies")
inbox.add_argument("--unacked", action="store_true", help="only replies without receipts")
inbox.add_argument("--json", action="store_true", help="print the original JSON response")
args = parser.parse_args()
base = os.getenv("MINIBOX_URL", "http://127.0.0.1:4789").rstrip("/")
token = os.getenv("MINIBOX_TOKEN", "")
if "\n" in token or "\r" in token:
    parser.error("Invalid MINIBOX_TOKEN")


def request(path, body=None, timeout=10):
    cmd = ["curl", "-q", "-sS", "--connect-timeout", "4", "--max-time", str(timeout),
           "--proto", "=http,https", "--write-out", "\n%{http_code}"]
    headers = ""
    if token:
        # Keep the token out of process arguments and never follow redirects.
        headers = "Authorization: Bearer " + token + "\n"
        cmd.extend(["-H", "@-"])
    if body is not None:
        cmd.extend(["-H", "Content-Type: application/json", "--data-binary", json.dumps(body, ensure_ascii=False)])
    result = subprocess.run(cmd + ["--url", base + path], input=headers, stdout=subprocess.PIPE, text=True)
    if result.returncode:
        sys.exit(result.returncode)
    raw, _, status = result.stdout.rpartition("\n")
    if not status.startswith("2"):
        sys.exit("MiniBox HTTP " + status + ": " + raw)
    try:
        payload = json.loads(raw)
    except ValueError:
        sys.exit("Invalid MiniBox JSON response")
    if not isinstance(payload, dict):
        sys.exit("Expected a MiniBox JSON object")
    return payload


def show(payload):
    print(json.dumps(payload, ensure_ascii=False, indent=2), flush=True)


if args.command == "health":
    data = request("/health")
    if data.get("ok") is not True or data.get("service") != "minibox-mcp-hub" or not data.get("version"):
        sys.exit("MiniBox MCP unavailable")
    print("MiniBox MCP v" + str(data["version"]) + " · OK")
elif args.command == "verify":
    nonce = str(uuid.uuid4())
    data = request("/api/v1/verify-2way", {"nonce": nonce})
    if data.get("nonce") != nonce or data.get("inbox_ready") is not True or data.get("authenticated") is not True:
        sys.exit("2-Way verification failed: check nonce, inbox and MINIBOX_TOKEN")
    print("2-Way OK · authenticated · nonce verified · inbox ready")
elif args.command == "inbox":
    data = request("/api/inbox" + ("" if args.unacked else "?include_acknowledged=true"))
    if args.json:
        show(data)
    else:
        for row in data["responses"]:
            state = row.get("terminal_phase") or ("received" if row.get("acknowledged_at") else "unacked")
            print("[{}] {} · {} · {}".format(state, row["interaction_id"], row["response_id"], row["action_label"]))
            if row.get("note"):
                print(row["note"])
            for field in ("form_values", "selected_option_ids", "checked_ids"):
                if row.get(field):
                    print(field, json.dumps(row[field], ensure_ascii=False))
        print("{} replies{}".format(data["count"], " · more available" if data.get("has_more") else ""))
elif args.command == "post":
    body = dict(text=args.title, details=args.body, source=args.source, priority="urgent" if args.urgent else "normal")
    if args.full_content:
        body["full_content"] = args.full_content
    show(request("/api/items", body))
else:
    if args.wait < 0 or not args.evidence.strip():
        parser.error("--wait must be non-negative and --evidence must contain text")
    body = dict(text=args.title, source=args.source, template=args.template, full_content=args.evidence, multi_turn=True)
    # These CLI shortcuts need explicit controls. Only approval is a built-in template.
    if args.template == "quick_choice":
        body["actions"] = [dict(id="yes", label="Sim", style="primary"), dict(id="no", label="Não")]
    elif args.template == "input_request":
        body["input"] = dict(placeholder="Sua resposta", required=True, submit_label="Enviar")
        body["actions"] = [dict(id="submit", label="Enviar", requires_input=True)]
    data = request("/api/interactions", body)
    show(data)
    deadline = time.monotonic() + args.wait
    while args.wait and data.get("status") in (None, "pending", "viewed"):
        remaining = int((deadline - time.monotonic()) * 1000)
        if remaining <= 0:
            break
        wait_ms = min(25000, remaining)
        path = "/api/interactions/" + quote(data["interaction_id"], safe="") + "?wait_ms=" + str(wait_ms)
        data = request(path, timeout=wait_ms / 1000 + 5)
        if not data.get("timed_out") or data.get("response"):
            break
    if args.wait:
        show(data)
        if data.get("status") != "responded":
            sys.exit("No human response. Never treat a timeout or a closed card as approval.")
PY
