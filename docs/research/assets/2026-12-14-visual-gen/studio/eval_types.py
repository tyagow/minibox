#!/usr/bin/env python3
"""
Evaluate local Splash LLM (Qwen4-35B-A3B) on 30 invented PT-BR agent reports:
- JSON validity %
- Visualization type classification accuracy %
- Invented-fact rate (numbers in generated spec not present in source text)
- p50 / p95 latency (sequential calls)

Stdlib only. Saves detailed output to eval_results.json next to eval_set.json.
"""

import json
import math
import os
import re
import sys
import time
import urllib.request

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
EVAL_PATH = os.path.join(BASE_DIR, "eval_set.json")
OUT_PATH = os.path.join(BASE_DIR, "eval_results.json")
API_URL = os.environ.get("SPLASH_URL", "http://127.0.0.1:8000/v1/chat/completions")
MODEL = os.environ.get(
    "SPLASH_MODEL", "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M"
)

VALID_KINDS = [
    "status",
    "compare",
    "flow",
    "timeline",
    "trend",
    "risk",
    "checklist",
    "incident",
    "before_after",
    "dependencies",
    "poster",
]

SYSTEM_PROMPT = """You classify a short PT-BR agent report into ONE visualization type and fill a compact JSON card spec.
Return ONLY valid JSON, no markdown fences, no prose.

Allowed values for "kind" (pick the SINGLE best match):
- "status": completed run/job summary with current counts/KPIs (e.g. X/Y tests, backup finished, indexing 100%). NOT a before/after optimization, NOT a task checklist with pending items.
- "compare": choosing between 2 or 3 explicit options with trade-offs and a recommendation ("ou", "vs", "decisão", "escolha", "recomendação").
- "flow": how a process or pipeline moves step-by-step (stage 1 -> stage 2 -> stage 3) WITHOUT fixed calendar dates/clock times and WITHOUT blocking dependency graphs.
- "timeline": chronological schedule, itinerary, or milestone history with explicit dates or clock times (e.g. 05/04, 06:30, marcos por data).
- "trend": the SAME metric measured across 3+ time points/versions (months, weeks, v1.1..v1.4) showing upward/downward trajectory.
- "risk": audit or risk check where items are graded by severity (crítico/alto/atenção/médio/ok/baixo — traffic-light triage).
- "checklist": task/preparation list showing which items are done vs. pending/blocked ("feito", "pendente", "bloqueado", "faltam X tarefas").
- "incident": outage or failure postmortem explaining what broke: symptom + root cause ("causa raiz") + impact + fix/mitigation.
- "before_after": result of a single optimization/change comparing old value vs. new value ("caiu de X para Y", "passou de A para B", "subiu de C para D").
- "dependencies": tasks/modules where one blocks or unlocks another ("depende de", "só após", "bloqueador", "gargalo", "ordem obrigatória").
- "poster": qualitative synthesis, research takeaway, or experiment summary with 1 central insight and key takeaways (not a numeric status run, checklist, or A/B choice).

JSON schema:
{
  "kind": "<one of the 11 kinds above>",
  "title": "<=6 words PT-BR",
  "big": "main number, ratio, or <=12 char verdict copied from source text",
  "items": [{"label": "<=5 words PT-BR", "value": "<=16 chars", "tone": "good|warn|bad|neutral"}],
  "steps": ["<=6 words PT-BR each"],
  "next": "<=10 words PT-BR from source text, or empty string \"\" if source has no next step"
}

STRICT FACTUALITY RULES:
1. NEVER invent numbers, percentages, dates, counts, or next steps not explicitly present in the source text.
2. Copy numbers and units faithfully from the source text (do NOT compute new totals, counts, or percentages that are not written in the text; e.g., if the text does not state "3/5" or "5 etapas", do not put a computed number in "big").
3. If the source text does not state a next step, set "next": "".
4. Field guidance:
   - status: 2-4 KPI items, steps=[]
   - compare: 2-3 option items, big = recommended option name, steps=[]
   - flow: 3-6 steps in order, items=[]
   - timeline: 3-5 dated/timed items (label=date/time, value=milestone), steps=[]
   - trend: 3-6 series items (label=period/version, value=metric), steps=[]
   - risk: 3-4 risk items with tone bad/warn/good, steps=[]
   - checklist: 3-6 task items with value Feito/Pendente/Bloqueado and tone good/warn/bad, steps=[]
   - incident: items for Sintoma, Causa raiz, Impacto, Correção, steps=[]
   - before_after: items comparing old -> new values, steps=[]
   - dependencies: 3-5 items or steps showing "A -> B" blocking order
   - poster: 2-4 takeaway items, steps=[]
"""

# Regex matching numeric tokens (handles PT-BR decimals/thousands like 12.480, 1,8, 06:30, 05/04, -81%, v1.4)
NUM_TOKEN_RE = re.compile(r"\d+(?:[.,:/]\d+)*")


def extract_number_atoms(text: str) -> set[str]:
    """Extract normalized numeric values from text, plus split components of compound tokens like 38/40 or 14:05."""
    atoms: set[str] = set()
    for m in NUM_TOKEN_RE.finditer(text):
        tok = m.group(0)
        atoms.add(normalize_num(tok))
        # Also allow sub-parts of dates/times/ratios/versions (e.g. 38/40 -> 38, 40; 14:05 -> 14, 05; 1.4 -> 1, 4)
        for sep in ("/", ":"):
            if sep in tok:
                for part in tok.split(sep):
                    if part:
                        atoms.add(normalize_num(part))
    return atoms


def normalize_num(s: str) -> str:
    """Normalize PT-BR / EN numeric formatting so '1,6' matches '1.6' and '06' matches '6'."""
    s = s.strip()
    # Keep dates/times/ratios intact if they contain / or :
    if "/" in s or ":" in s:
        parts = re.split(r"([/:])", s)
        return "".join(str(int(p)) if p.isdigit() else p for p in parts)
    # Thousands separator like 12.480 or 1.800 -> 12480
    if re.fullmatch(r"\d{1,3}(?:\.\d{3})+", s):
        return s.replace(".", "")
    # Decimal comma -> dot
    s_dot = s.replace(",", ".")
    try:
        val = float(s_dot)
        if val.is_integer():
            return str(int(val))
        return f"{val:g}"
    except ValueError:
        return s_dot


def extract_spec_numbers(spec: dict) -> list[tuple[str, str]]:
    """Collect (field_path, raw_number_token) from all text fields of the generated spec."""
    found: list[tuple[str, str]] = []

    def walk(obj, path: str):
        if isinstance(obj, str):
            for m in NUM_TOKEN_RE.finditer(obj):
                found.append((path, m.group(0)))
        elif isinstance(obj, list):
            for idx, el in enumerate(obj):
                walk(el, f"{path}[{idx}]")
        elif isinstance(obj, dict):
            for k, v in obj.items():
                if k in ("kind", "tone"):
                    continue
                walk(v, f"{path}.{k}" if path else k)

    walk(spec, "")
    return found


def check_invented_numbers(source_text: str, spec: dict) -> list[dict]:
    """Return list of numeric tokens in spec that do not appear in source_text."""
    src_atoms = extract_number_atoms(source_text)
    spec_nums = extract_spec_numbers(spec)
    invented = []
    for path, raw_tok in spec_nums:
        norm = normalize_num(raw_tok)
        if norm in src_atoms:
            continue
        # Check compound ratio/time where both parts exist in source (e.g. "38 de 40" -> "38/40")
        if "/" in raw_tok or ":" in raw_tok:
            parts = [normalize_num(p) for p in re.split(r"[/:]", raw_tok) if p]
            if parts and all(p in src_atoms for p in parts):
                continue
        invented.append({"field": path, "token": raw_tok, "normalized": norm})
    return invented


def percentile(values: list[float], p: float) -> float:
    if not values:
        return 0.0
    xs = sorted(values)
    k = (len(xs) - 1) * (p / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return xs[int(k)]
    return xs[f] + (xs[c] - xs[f]) * (k - f)


def call_llm(text: str) -> tuple[dict | None, str, float, dict]:
    body = {
        "model": MODEL,
        "temperature": 0.1,
        "max_tokens": 700,
        "reasoning_effort": "low",
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": text},
        ],
    }
    req = urllib.request.Request(
        API_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=300) as resp:
        payload = json.loads(resp.read().decode("utf-8"))
    dt = time.perf_counter() - t0

    raw = (payload["choices"][0]["message"].get("content") or "").strip()
    start = raw.find("{")
    end = raw.rfind("}")
    candidate = raw[start : end + 1] if start != -1 and end > start else raw
    try:
        spec = json.loads(candidate)
        if not isinstance(spec, dict):
            spec = None
    except Exception:
        spec = None
    return spec, raw, dt, payload.get("usage") or {}


def main() -> int:
    with open(EVAL_PATH, "r", encoding="utf-8") as f:
        dataset = json.load(f)

    results = []
    latencies = []
    valid_count = 0
    correct_kind_count = 0
    cards_with_invented = 0
    total_spec_nums = 0
    total_invented_nums = 0

    print(f"Running sequential eval on {len(dataset)} reports via {API_URL} ({MODEL})...")
    for idx, sample in enumerate(dataset, 1):
        sid = sample["id"]
        expected = sample["label"]
        text = sample["text"]
        try:
            spec, raw, dt, usage = call_llm(text)
            err = None
        except Exception as exc:
            spec, raw, dt, usage = None, "", 0.0, {}
            err = str(exc)

        latencies.append(dt)
        valid_json = (
            spec is not None
            and isinstance(spec.get("kind"), str)
            and spec.get("kind") in VALID_KINDS
            and isinstance(spec.get("title"), str)
        )
        predicted = spec.get("kind") if isinstance(spec, dict) else None
        kind_ok = valid_json and (predicted == expected)

        invented = []
        spec_num_count = 0
        if valid_json and spec is not None:
            valid_count += 1
            spec_num_count = len(extract_spec_numbers(spec))
            total_spec_nums += spec_num_count
            invented = check_invented_numbers(text, spec)
            total_invented_nums += len(invented)
            if invented:
                cards_with_invented += 1
        if kind_ok:
            correct_kind_count += 1

        results.append(
            {
                "id": sid,
                "expected": expected,
                "predicted": predicted,
                "valid_json": valid_json,
                "kind_ok": kind_ok,
                "seconds": round(dt, 2),
                "spec_num_count": spec_num_count,
                "invented_numbers": invented,
                "spec": spec,
                "raw": raw if not valid_json else None,
                "error": err,
                "usage": usage,
            }
        )
        inv_str = f" INVENTED={invented}" if invented else ""
        mark = "OK" if kind_ok else ("BAD_JSON" if not valid_json else f"WRONG({predicted}!={expected})")
        print(f"[{idx:02d}/{len(dataset)}] {sid:16s} {dt:5.2f}s  {mark}{inv_str}", flush=True)

    n = len(dataset)
    summary = {
        "model": MODEL,
        "total_reports": n,
        "valid_json_count": valid_count,
        "valid_json_pct": round(100.0 * valid_count / n, 1),
        "type_accuracy_count": correct_kind_count,
        "type_accuracy_pct": round(100.0 * correct_kind_count / n, 1),
        "cards_with_invented_numbers": cards_with_invented,
        "invented_card_rate_pct": round(100.0 * cards_with_invented / max(valid_count, 1), 1),
        "total_spec_numbers": total_spec_nums,
        "total_invented_numbers": total_invented_nums,
        "invented_number_rate_pct": round(100.0 * total_invented_nums / max(total_spec_nums, 1), 2),
        "latency_min_s": round(min(latencies), 2) if latencies else 0.0,
        "latency_p50_s": round(percentile(latencies, 50), 2),
        "latency_p95_s": round(percentile(latencies, 95), 2),
        "latency_max_s": round(max(latencies), 2) if latencies else 0.0,
        "latency_mean_s": round(sum(latencies) / max(len(latencies), 1), 2),
    }

    with open(OUT_PATH, "w", encoding="utf-8") as f:
        json.dump({"summary": summary, "results": results}, f, ensure_ascii=False, indent=2)

    print("\n=== SUMMARY ===")
    for k, v in summary.items():
        print(f"  {k}: {v}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
