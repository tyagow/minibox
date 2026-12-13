#!/usr/bin/env python3
"""Zero-dependency MiniBox Veto Radar SSE Push-Wake Bridge for T3 Code & remote/local AI agents.

Subscribes to `GET <base_url>/api/responses/stream`, auto-reconnects with exponential backoff,
and streams structured Veto human replies (`event: interaction_response`) immediately to stdout
with zero polling.

Examples:
    # Local Mac agent:
    ./scripts/t3-veto-bridge.py --url http://127.0.0.1:4789 --once --json

    # Remote M5 Max / VPS agent over Tailscale:
    MINIBOX_TOKEN=mbtp_... ./scripts/t3-veto-bridge.py --url https://mac.tail39447a.ts.net --token-env MINIBOX_TOKEN

    # Built-in deterministic self-test:
    python3 scripts/t3-veto-bridge.py --self-test
"""

from __future__ import annotations

import argparse
import http.client
import http.server
import io
import json
import os
import random
import signal
import socket
import ssl
import sys
import threading
import time
import urllib.parse
from dataclasses import dataclass
from typing import Any, Callable, Iterator, Optional


STREAM_PATH = "/api/responses/stream"


@dataclass(frozen=True)
class SSEEvent:
    event: str
    data: str
    event_id: Optional[str] = None
    retry_ms: Optional[int] = None


def build_stream_url(raw_url: str) -> urllib.parse.ParseResult:
    """Normalize a MiniBox base URL or explicit SSE stream URL and validate its scheme/host."""
    candidate = (raw_url or "").strip()
    if not candidate:
        raise ValueError("URL must not be empty.")
    parsed = urllib.parse.urlparse(candidate)
    if parsed.scheme not in ("http", "https"):
        raise ValueError(f"Unsupported URL scheme '{parsed.scheme}'; expected http or https.")
    if not parsed.hostname:
        raise ValueError(f"URL '{candidate}' is missing a hostname.")

    path = parsed.path.rstrip("/")
    if not path.endswith(STREAM_PATH):
        path = f"{path}{STREAM_PATH}" if path else STREAM_PATH

    return parsed._replace(path=path, fragment="")


def iter_sse_events(line_iter: Iterator[bytes]) -> Iterator[SSEEvent]:
    """Incrementally parse an SSE byte-line stream into `SSEEvent` frames."""
    event_type = "message"
    data_lines: list[str] = []
    event_id: Optional[str] = None
    retry_ms: Optional[int] = None

    for raw_line in line_iter:
        if not raw_line:
            break
        line = raw_line.decode("utf-8", errors="replace").rstrip("\r\n")

        if line == "":
            if data_lines:
                yield SSEEvent(
                    event=event_type or "message",
                    data="\n".join(data_lines),
                    event_id=event_id,
                    retry_ms=retry_ms,
                )
            event_type = "message"
            data_lines = []
            event_id = None
            retry_ms = None
            continue

        if line.startswith(":"):
            # Heartbeat / keep-alive comment (`: connected`, `: ping`).
            continue

        if ":" in line:
            field, value = line.split(":", 1)
            if value.startswith(" "):
                value = value[1:]
        else:
            field, value = line, ""

        if field == "event":
            event_type = value
        elif field == "data":
            data_lines.append(value)
        elif field == "id":
            event_id = value
        elif field == "retry":
            try:
                parsed_retry = int(value)
                if parsed_retry >= 0:
                    retry_ms = parsed_retry
            except ValueError:
                pass


def parse_interaction_payload(frame: SSEEvent) -> Optional[dict[str, Any]]:
    """Decode an `interaction_response` SSE frame into a normalized structured dictionary."""
    if frame.event not in ("interaction_response", "message"):
        return None
    try:
        raw = json.loads(frame.data)
    except json.JSONDecodeError:
        return None
    if not isinstance(raw, dict):
        return None

    response = raw.get("response") if isinstance(raw.get("response"), dict) else {}
    return {
        "event": raw.get("event") or frame.event,
        "interaction_id": raw.get("interaction_id"),
        "item_id": raw.get("item_id"),
        "status": raw.get("status"),
        "timestamp": raw.get("timestamp"),
        "response_id": response.get("id"),
        "action_id": response.get("action_id"),
        "action_label": response.get("action_label"),
        "input_text": response.get("input_text"),
        "decision_answers": response.get("decision_answers"),
        "selected_variant_id": response.get("selected_variant_id"),
        "visual_pins": response.get("visual_pins"),
        "raw": raw,
    }


def format_human_reply(reply: dict[str, Any]) -> str:
    """Format a structured Veto human reply cleanly for terminal / agent logs."""
    interaction_id = reply.get("interaction_id") or "<unknown>"
    status = reply.get("status") or "unknown"
    action = reply.get("action_id") or reply.get("action_label") or "-"
    response_id = reply.get("response_id") or "-"

    lines = [
        f"[VETO REPLY] interaction={interaction_id} status={status} action={action} response_id={response_id}"
    ]
    if reply.get("item_id"):
        lines.append(f"  item_id: {reply['item_id']}")
    if reply.get("input_text"):
        lines.append(f"  note: {reply['input_text']}")
    if reply.get("selected_variant_id"):
        lines.append(f"  selected_variant: {reply['selected_variant_id']}")
    pins = reply.get("visual_pins")
    if isinstance(pins, list) and pins:
        for pin in pins:
            if isinstance(pin, dict):
                num = pin.get("number", "?")
                variant = pin.get("variant_id", "?")
                note = pin.get("note") or pin.get("comment") or ""
                lines.append(f"  pin #{num} ({variant}): {note}")
    answers = reply.get("decision_answers")
    if isinstance(answers, dict) and answers:
        for item_key in sorted(answers.keys()):
            ans = answers[item_key]
            if isinstance(ans, dict):
                choice = ans.get("choice", "?")
                note = ans.get("note")
                suffix = f" — {note}" if note else ""
                lines.append(f"  decision[{item_key}]: {choice}{suffix}")
    return "\n".join(lines)


def compute_backoff(attempt: int, initial: float, maximum: float, jitter: float = 0.15) -> float:
    """Compute bounded exponential backoff with optional jitter."""
    base = min(maximum, initial * (2 ** max(0, attempt - 1)))
    if jitter <= 0:
        return base
    factor = 1.0 + random.uniform(-jitter, jitter)
    return max(0.05, min(maximum, base * factor))


def open_sse_connection(
    parsed: urllib.parse.ParseResult,
    token: Optional[str],
    timeout: float,
) -> tuple[http.client.HTTPConnection, http.client.HTTPResponse]:
    """Open a streaming HTTP/HTTPS connection to `/api/responses/stream`."""
    host = parsed.hostname or ""
    port = parsed.port or (443 if parsed.scheme == "https" else 80)
    if parsed.scheme == "https":
        context = ssl.create_default_context()
        conn: http.client.HTTPConnection = http.client.HTTPSConnection(
            host, port, timeout=timeout, context=context
        )
    else:
        conn = http.client.HTTPConnection(host, port, timeout=timeout)

    headers = {
        "Accept": "text/event-stream",
        "Cache-Control": "no-cache",
        "Connection": "keep-alive",
        "User-Agent": "minibox-t3-veto-bridge/1.0",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"

    request_target = parsed.path + (f"?{parsed.query}" if parsed.query else "")
    conn.request("GET", request_target, headers=headers)
    resp = conn.getresponse()
    if resp.status != 200:
        detail = resp.read(256).decode("utf-8", errors="replace").strip()
        conn.close()
        raise RuntimeError(f"HTTP {resp.status} {resp.reason}: {detail}")
    return conn, resp


def run_bridge(
    url: str,
    token: Optional[str],
    *,
    once: bool = False,
    json_output: bool = False,
    interaction_id_filter: Optional[str] = None,
    initial_backoff: float = 1.0,
    max_backoff: float = 30.0,
    timeout: float = 45.0,
    out_stream: Optional[io.TextIOBase] = None,
    err_stream: Optional[io.TextIOBase] = None,
    stop_event: Optional[threading.Event] = None,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> int:
    """Subscribe to Veto's SSE response stream and emit structured human replies."""
    parsed = build_stream_url(url)
    stdout = out_stream or sys.stdout
    stderr = err_stream or sys.stderr
    attempt = 0

    while stop_event is None or not stop_event.is_set():
        conn: Optional[http.client.HTTPConnection] = None
        try:
            conn, resp = open_sse_connection(parsed, token=token, timeout=timeout)
            attempt = 0  # Reset backoff once connected.

            def _lines() -> Iterator[bytes]:
                while stop_event is None or not stop_event.is_set():
                    line = resp.fp.readline()
                    if not line:
                        break
                    yield line

            for frame in iter_sse_events(_lines()):
                reply = parse_interaction_payload(frame)
                if reply is None:
                    continue
                if interaction_id_filter and reply.get("interaction_id") != interaction_id_filter:
                    continue

                if json_output:
                    stdout.write(json.dumps(reply, ensure_ascii=False, sort_keys=True) + "\n")
                else:
                    stdout.write(format_human_reply(reply) + "\n")
                stdout.flush()

                if once:
                    return 0

            # Stream closed by peer; fall through to reconnect unless stopping.
            if stop_event is not None and stop_event.is_set():
                return 0
            raise ConnectionError("SSE stream closed by server.")

        except (OSError, http.client.HTTPException, RuntimeError, ConnectionError, socket.timeout) as exc:
            if stop_event is not None and stop_event.is_set():
                return 0
            attempt += 1
            delay = compute_backoff(attempt, initial=initial_backoff, maximum=max_backoff)
            stderr.write(
                f"[veto-bridge] disconnected ({exc}); reconnecting in {delay:.2f}s (attempt {attempt})\n"
            )
            stderr.flush()
            if stop_event is not None:
                if stop_event.wait(delay):
                    return 0
            else:
                sleep_fn(delay)
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass

    return 0


def run_self_test() -> int:
    """Deterministic zero-dependency self-test covering URL normalization, SSE parsing, auth, formatting & reconnect."""
    # 1. URL normalization checks
    assert build_stream_url("http://127.0.0.1:4789").geturl() == "http://127.0.0.1:4789/api/responses/stream"
    assert build_stream_url("https://mac.tail39447a.ts.net/").geturl() == "https://mac.tail39447a.ts.net/api/responses/stream"
    assert (
        build_stream_url("http://100.65.101.108:4789/api/responses/stream").geturl()
        == "http://100.65.101.108:4789/api/responses/stream"
    )
    try:
        build_stream_url("ftp://127.0.0.1:4789")
        raise AssertionError("Expected ValueError for unsupported scheme")
    except ValueError:
        pass

    # 2. Backoff monotonicity & cap checks
    b1 = compute_backoff(1, initial=0.5, maximum=4.0, jitter=0.0)
    b2 = compute_backoff(2, initial=0.5, maximum=4.0, jitter=0.0)
    b5 = compute_backoff(5, initial=0.5, maximum=4.0, jitter=0.0)
    assert b1 == 0.5 and b2 == 1.0 and b5 == 4.0

    # 3. Live ephemeral HTTP SSE server testing reconnect, Bearer auth, comments, and structured event parsing
    expected_token = "mbtp_selftest_secret_token_do_not_print"
    state = {"connections": 0, "auth_headers": []}

    sample_event = {
        "event": "interaction_response",
        "interaction_id": "ix_selftest_001",
        "item_id": "11111111-2222-3333-4444-555555555555",
        "status": "responded",
        "timestamp": "2026-12-13T14:00:00Z",
        "response": {
            "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            "action_id": "approve",
            "action_label": "Approve",
            "input_text": "Ship it over Tailscale!",
            "decision_answers": {"D1": {"choice": "accept", "note": "looks clean"}},
            "selected_variant_id": "b",
            "visual_pins": [{"number": 1, "variant_id": "b", "x_pct": 0.5, "y_pct": 0.25, "note": "tighten padding"}],
        },
    }

    class MockSSEHandler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            if self.path != STREAM_PATH:
                self.send_response(404)
                self.end_headers()
                return
            auth = self.headers.get("Authorization", "")
            state["auth_headers"].append(auth)
            if auth != f"Bearer {expected_token}":
                self.send_response(401)
                self.end_headers()
                self.wfile.write(b'{"error":"Unauthorized"}')
                return

            state["connections"] += 1
            if state["connections"] == 1:
                # Drop first connection after sending connected comment to verify exponential backoff reconnect.
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                self.wfile.write(b": connected\n\n")
                self.wfile.flush()
                return

            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b": connected\n\n")
            self.wfile.write(b": ping\n\n")
            payload_bytes = json.dumps(sample_event, sort_keys=True).encode("utf-8")
            self.wfile.write(b"event: interaction_response\ndata: " + payload_bytes + b"\n\n")
            self.wfile.flush()

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockSSEHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    try:
        out_buf = io.StringIO()
        err_buf = io.StringIO()
        rc = run_bridge(
            f"http://127.0.0.1:{port}",
            token=expected_token,
            once=True,
            json_output=True,
            initial_backoff=0.05,
            max_backoff=0.1,
            timeout=5.0,
            out_stream=out_buf,
            err_stream=err_buf,
        )
        assert rc == 0, f"Expected exit code 0, got {rc}"
        assert state["connections"] == 2, f"Expected reconnect (2 connections), got {state['connections']}"
        assert all(h == f"Bearer {expected_token}" for h in state["auth_headers"])
        assert expected_token not in out_buf.getvalue(), "Token leaked to stdout!"
        assert expected_token not in err_buf.getvalue(), "Token leaked to stderr!"

        decoded = json.loads(out_buf.getvalue().strip())
        assert decoded["interaction_id"] == "ix_selftest_001"
        assert decoded["action_id"] == "approve"
        assert decoded["input_text"] == "Ship it over Tailscale!"
        assert decoded["decision_answers"]["D1"]["choice"] == "accept"
        assert decoded["selected_variant_id"] == "b"

        formatted = format_human_reply(decoded)
        assert "ix_selftest_001" in formatted
        assert "Ship it over Tailscale!" in formatted
        assert "decision[D1]: accept" in formatted
        assert "pin #1 (b): tighten padding" in formatted
    finally:
        server.shutdown()
        server.server_close()

    print("SELF_TEST=PASS")
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Subscribe to MiniBox Veto Radar SSE replies (/api/responses/stream)."
    )
    parser.add_argument(
        "--url",
        default=os.environ.get("MINIBOX_URL", "http://127.0.0.1:4789"),
        help="MiniBox base URL (default: $MINIBOX_URL or http://127.0.0.1:4789)",
    )
    parser.add_argument(
        "--token-env",
        default="MINIBOX_TOKEN",
        help="Environment variable name containing the Bearer token (default: MINIBOX_TOKEN)",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="Exit 0 immediately after receiving the first matching human reply.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit compact single-line JSON per event for programmatic consumption.",
    )
    parser.add_argument(
        "--interaction-id",
        default=None,
        help="Optional interaction_id filter.",
    )
    parser.add_argument(
        "--initial-backoff",
        type=float,
        default=1.0,
        help="Initial reconnect delay in seconds (default: 1.0).",
    )
    parser.add_argument(
        "--max-backoff",
        type=float,
        default=30.0,
        help="Maximum reconnect delay in seconds (default: 30.0).",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=45.0,
        help="Socket read timeout in seconds (default: 45.0, >20s server heartbeat).",
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Run built-in deterministic self-test and exit.",
    )
    return parser.parse_args(argv)


def main(argv: Optional[list[str]] = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.self_test:
        return run_self_test()

    token = os.environ.get(args.token_env, "").strip() or None
    stop_event = threading.Event()

    def _handle_signal(_signum: int, _frame: Any) -> None:
        stop_event.set()

    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    try:
        return run_bridge(
            args.url,
            token=token,
            once=args.once,
            json_output=args.json,
            interaction_id_filter=args.interaction_id,
            initial_backoff=max(0.1, args.initial_backoff),
            max_backoff=max(0.1, args.max_backoff),
            timeout=max(1.0, args.timeout),
            stop_event=stop_event,
        )
    except ValueError as exc:
        sys.stderr.write(f"[veto-bridge] invalid configuration: {exc}\n")
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
