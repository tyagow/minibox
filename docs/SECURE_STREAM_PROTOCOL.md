# MiniBox Secure Stream Protocol v1 (Closed Defense Feed)

MiniBox **Ticker → Feeds & Streams** connects engineers' Macs to a **private, authenticated server** over **HTTPS + Server-Sent Events (SSE)** so live cyber-defense alerts, attack telemetry, defense timelines, and threat-intel news stream across the team in real time — while letting each engineer opt into only the channels they want.

---

## 1. Security Model (Production War-Room Defaults)

| Layer | Requirement | Enforced Where |
|-------|-------------|----------------|
| **Transport** | **HTTPS (TLS 1.2/1.3) required** for all non-localhost servers. Cleartext HTTP is blocked by `TickerRemoteStreamSecurity` unless `allowInsecureLocalhost` is explicitly enabled for `127.0.0.1` / `localhost`. | MiniBox Client + Server |
| **Token Scoping** | Issue **separate read-only subscriber tokens** (for engineers' MiniBox clients: `GET /channels`, `GET /events`, `GET /stream`) and **write publisher tokens** (for WAF webhooks, AI defense agents, CI, SOC bots: `POST /events`, `DELETE /events/:dedupe_key`). | Your Backend |
| **Token Storage** | Subscriber tokens are stored exclusively in **macOS Keychain** (`com.tiago.minibox.ticker.streams`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) — never written to plaintext JSON or `UserDefaults`. | MiniBox Client |
| **Zero Remote JS** | Visuals (KPI metrics, sparklines/bar charts, defense timelines, IOC tags) are **pure JSON data** rendered natively by SwiftUI. MiniBox never executes untrusted remote HTML/JS. | MiniBox Client |
| **Same-Origin Images** | Optional `visual.image_url` only receives the `Authorization: Bearer` header when its scheme, host, and port exactly match the stream's base URL. | MiniBox Client |
| **Audit & Revocation** | Log every token issuance, SSE connect/disconnect, and `POST /events` publish with actor identity + IP. Revoking a token immediately returns `401`/`403`, which stops MiniBox from retrying. | Your Backend |

---

## 2. Endpoints to Add to Your Existing Backend

Mount these 3 read-only endpoints (plus 1 write endpoint for publishers) under any HTTPS prefix, e.g. `https://soc.internal.company.com/minibox-feed`.

### A. `GET /channels` — Discover Opt-In Categories
Auth: `Authorization: Bearer <subscriber-token>`

```json
{
  "channels": [
    { "id": "waf-attacks", "name": "WAF & Edge Attacks", "description": "Live L7/DDoS spikes and edge blocks", "category": "defense" },
    { "id": "ai-defense",  "name": "AI Defense Agents",  "description": "Autonomous triage & mitigations",     "category": "defense" },
    { "id": "infra-alerts","name": "Infra & SRE",        "description": "Origin latency, DB, queues",          "category": "infra"   },
    { "id": "war-room",    "name": "War Room Updates",   "description": "Manual engineer sitreps",             "category": "ops"     },
    { "id": "cve-news",    "name": "Threat Intel & CVEs","description": "Curated advisories & zero-days",      "category": "intel"   }
  ]
}
```

### B. `GET /events?channels=waf-attacks,ai-defense&limit=30` — Initial Snapshot
Auth: `Authorization: Bearer <subscriber-token>`

Returns the most recent active events matching the engineer's opted-in `channels` (if omitted, return all channels permitted for that token):

```json
{
  "events": [
    {
      "dedupe_key": "inc-waf-2026-884",
      "text": "L7 Credential Stuffing Spike on /api/v1/auth — 14.2k req/s",
      "details": "Distributed residential proxy surge detected across 4 ASNs. Origin protected; AI Defense Agent deploying JA4 challenge rule #WAF-884.",
      "source": "Edge WAF",
      "channel": "waf-attacks",
      "category": "L7 Attack",
      "priority": "breaking",
      "status": "detected",
      "pinned": true,
      "ttl_minutes": 180,
      "url": "https://soc.internal.company.com/incidents/884",
      "visual": {
        "metrics": [
          { "label": "Attack Rate",   "value": "14.2k/s", "delta": "+2,740%",    "tone": "critical" },
          { "label": "Origin Health", "value": "99.98%",  "delta": "Protected",  "tone": "good"     },
          { "label": "Source IPs",    "value": "312",     "delta": "4 ASNs",     "tone": "warning"  }
        ],
        "series": {
          "title": "Blocked Requests / sec",
          "unit": "req/s",
          "chart_type": "sparkline",
          "threshold": 5000,
          "points": [
            { "label": "-10m", "value": 420 },
            { "label": "-6m",  "value": 510 },
            { "label": "-2m",  "value": 11400 },
            { "label": "now",  "value": 14200 }
          ]
        },
        "timeline": [
          { "timestamp": "21:40", "actor": "Edge WAF",         "summary": "Threshold 5k req/s breached", "status": "detected" },
          { "timestamp": "21:41", "actor": "AI Defense Agent", "summary": "Staged JA4 rule #WAF-884",    "status": "mitigating" }
        ],
        "tags": ["/api/v1/auth", "ASN-14061", "WAF-884"],
        "diagram_mermaid": "flowchart LR\n  Botnet --> EdgeWAF --> AuthAPI"
      }
    }
  ]
}
```

**Supported `status` values:** `detected`, `investigating`, `mitigating`, `blocked`, `resolved`, `advisory`.
**Supported `priority` values:** `breaking` (aliases: `critical`, `sev0`, `sev1`, `p0`, `p1`), `high` (`warning`, `p2`), `normal`, `low`.
**Supported `tone` values:** `normal`, `good`, `warning`, `critical`.
**Supported `chart_type` values:** `sparkline`, `bars`.

### C. `GET /stream?channels=waf-attacks,ai-defense` — Real-Time SSE Feed
Auth: `Authorization: Bearer <subscriber-token>`
Headers: `Content-Type: text/event-stream`, `Cache-Control: no-cache`, `Connection: keep-alive`

MiniBox sends `Last-Event-ID` on automatic reconnect so your server can replay missed events seamlessly.

**Frame types:**
```
: ping

id: 1042
event: item
data: {"dedupe_key":"inc-waf-2026-884","text":"L7 Spike CONTAINED — Rule #WAF-884 dropped 99.7%","channel":"waf-attacks","priority":"high","status":"blocked","visual":{...}}

id: 1043
event: dismiss
data: {"dedupe_key":"inc-waf-2026-884"}
```

> **Live in-place updates:** Re-emitting an `event: item` with the **same `dedupe_key`** updates the headline, status (`detected → mitigating → blocked`), metrics, chart, and timeline live in place across every engineer's HUD and War Room without creating duplicate rows!

### D. `POST /events` — Publisher Ingestion (WAF, AI Defense Agents, Webhooks, Engineers)
Auth: `Authorization: Bearer <publisher-write-token>` (NEVER give this token to normal subscriber clients).
- Validates schema, records audit entry (`actor`, `timestamp`, `source_ip`, `dedupe_key`), stores latest state by `dedupe_key`, and fans out `event: item` to all connected SSE subscribers whose opted-in `channels` match.

### E. `POST /interactions/{interaction_id}/respond` — Secure Same-Origin 2-Way Decisions
Auth: `Authorization: Bearer <subscriber-token>` (server MUST additionally verify an explicit fail-closed approver allowlist such as `DEFENSE_FEED_APPROVER_SLACK_IDS` ∩ `ALLOWED_SLACK_USERS`).

An event in `GET /events` or `GET /stream` may attach an optional `interaction` object:
```json
{
  "interaction": {
    "interaction_id": "ad-case:inc_20261212_001",
    "status": "pending",
    "provenance": "Active Defense · Containment",
    "expires_at": "2026-12-12T22:15:00Z",
    "actions": [
      { "id": "approve", "label": "Aprovar contenção", "style": "primary", "requires_confirmation": true },
      { "id": "reject", "label": "Rejeitar", "style": "destructive", "requires_confirmation": true }
    ],
    "input": { "placeholder": "Motivo opcional para auditoria…", "required": false }
  }
}
```
**Security invariants enforced by MiniBox:**
- `callback_url` is NEVER decoded or honored on remote streams. Responses are sent **strictly** to `<stream.baseURL>/interactions/<percentEncodedInteractionID>/respond` (same scheme + host + port, HTTPS required).
- HTTP redirects are disabled (`willPerformHTTPRedirection -> nil`) so Bearer tokens and approvals can never leak cross-origin.
- Remote decisions ALWAYS require explicit confirmation in the open card before sending (never 1-click from collapsed rows).
- Zero fake success: MiniBox marks the decision completed **only** on HTTP `2xx` with `ok != false`; `401`/`403`/`409`/`5xx` leave the card open with the exact server error message.

---

## 3. Drop-In Reference Snippets

### Python (FastAPI)

```python
import asyncio, json
from fastapi import FastAPI, Depends, HTTPException, Header, Query
from fastapi.responses import StreamingResponse

app = FastAPI()
SUBSCRIBERS: list[tuple[set[str] | None, asyncio.Queue]] = []
RECENT_EVENTS: list[dict] = []

def require_read_token(authorization: str = Header(...)):
    token = authorization.removeprefix("Bearer ").strip()
    if not verify_subscriber_token(token):  # plug into your auth / DB / Vault
        raise HTTPException(status_code=401, detail="Invalid subscriber token")
    return token

def require_write_token(authorization: str = Header(...)):
    token = authorization.removeprefix("Bearer ").strip()
    if not verify_publisher_token(token):
        raise HTTPException(status_code=403, detail="Invalid publisher token")
    return token

@app.get("/minibox-feed/channels")
async def list_channels(_=Depends(require_read_token)):
    return {"channels": [
        {"id": "waf-attacks", "name": "WAF & Edge Attacks"},
        {"id": "ai-defense", "name": "AI Defense Agents"},
        {"id": "infra-alerts", "name": "Infra & SRE"},
        {"id": "war-room", "name": "War Room Updates"},
        {"id": "cve-news", "name": "Threat Intel & CVEs"},
    ]}

@app.get("/minibox-feed/events")
async def recent_events(channels: str | None = Query(None), limit: int = 30, _=Depends(require_read_token)):
    wanted = {c.strip().lower() for c in channels.split(",") if c.strip()} if channels else None
    items = [e for e in RECENT_EVENTS if not wanted or e.get("channel", "general").lower() in wanted]
    return {"events": items[:limit]}

@app.get("/minibox-feed/stream")
async def stream_events(channels: str | None = Query(None), _=Depends(require_read_token)):
    wanted = {c.strip().lower() for c in channels.split(",") if c.strip()} if channels else None
    q: asyncio.Queue = asyncio.Queue(maxsize=100)
    entry = (wanted, q)
    SUBSCRIBERS.append(entry)

    async def gen():
        try:
            while True:
                try:
                    event_id, name, payload = await asyncio.wait_for(q.get(), timeout=20.0)
                    yield f"id: {event_id}\nevent: {name}\ndata: {json.dumps(payload)}\n\n"
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
        finally:
            SUBSCRIBERS.remove(entry)

    return StreamingResponse(gen(), media_type="text/event-stream")

@app.post("/minibox-feed/events")
async def publish_event(payload: dict, _=Depends(require_write_token)):
    # Upsert by dedupe_key + broadcast to opted-in SSE subscribers
    key = payload.get("dedupe_key")
    if key:
        RECENT_EVENTS[:] = [e for e in RECENT_EVENTS if e.get("dedupe_key") != key]
    RECENT_EVENTS.insert(0, payload)
    del RECENT_EVENTS[200:]
    ch = payload.get("channel", "general").lower()
    event_id = str(int(asyncio.get_event_loop().time() * 1000))
    for wanted, q in list(SUBSCRIBERS):
        if not wanted or ch in wanted:
            if not q.full():
                q.put_nowait((event_id, "item", payload))
    return {"ok": True, "event_id": event_id}
```

### Node.js / TypeScript (Express / Fastify)

```ts
// GET /minibox-feed/stream?channels=waf-attacks,ai-defense
app.get('/minibox-feed/stream', requireSubscriberBearer, (req, res) => {
  const wanted = req.query.channels
    ? new Set(String(req.query.channels).split(',').map((s) => s.trim().toLowerCase()).filter(Boolean))
    : null;

  res.setHeader('Content-Type', 'text/event-stream');
  res.setHeader('Cache-Control', 'no-cache');
  res.setHeader('Connection', 'keep-alive');
  res.flushHeaders();

  const heartbeat = setInterval(() => res.write(': ping\n\n'), 20_000);
  const onEvent = (evt: { id: string; type: string; payload: any }) => {
    const ch = String(evt.payload.channel ?? 'general').toLowerCase();
    if (wanted && evt.type === 'item' && !wanted.has(ch)) return;
    res.write(`id: ${evt.id}\nevent: ${evt.type}\ndata: ${JSON.stringify(evt.payload)}\n\n`);
  };

  bus.on('defense_event', onEvent);
  req.on('close', () => {
    clearInterval(heartbeat);
    bus.off('defense_event', onEvent);
  });
});
```
