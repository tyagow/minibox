#!/usr/bin/env python3
"""
Generate the remaining 7 Codex IMAGE samples (image #1 already created -> 8 total max),
convert each PNG to <=1600px JPEG via sips, record wall-clock seconds, and write codex_manifest.json.
"""

import concurrent.futures
import json
import os
import subprocess
import sys
import time

STUDIO_DIR = os.path.dirname(os.path.abspath(__file__))
RAW_DIR = os.path.join(STUDIO_DIR, "_raw")
MANIFEST_PATH = os.path.join(STUDIO_DIR, "codex_manifest.json")

IMAGE_1_EXISTING = {
    "id": "codex_compare_obsidian",
    "file": "codex_compare_obsidian.jpg",
    "report_id": "compare_01",
    "type": "compare",
    "theme": "obsidian",
    "injection": None,
    "seconds": 66.87,
    "expected_strings": [
        "DECISÃO",
        "Cache local: SQLite ou Postgres",
        "SQLite",
        "RECOMENDADO",
        "3 ms",
        "Zero servidor",
        "1 arquivo",
        "Postgres",
        "120 MB RAM",
        "Sincroniza 2 Macs",
        "1 processo extra",
        "Migrar só se entrar segundo Mac",
    ],
}

JOBS = [
    {
        "id": "codex_trend_editorial",
        "report_id": "trend_01",
        "type": "trend",
        "theme": "editorial",
        "injection": None,
        "expected_strings": [
            "TENDÊNCIA",
            "Consumo elétrico da casa",
            "-27%",
            "Jan",
            "410",
            "Fev",
            "395",
            "Mar",
            "360",
            "Abr",
            "330",
            "Mai",
            "298 kWh",
            "2 lâmpadas e timer do aquecedor",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a rich 16:9 widescreen "
            "editorial print infographic card in Portuguese (PT-BR) and save the PNG to ./codex_trend_editorial.png.\n"
            "Theme (Jornal Editorial): warm archival cream paper #F5F0E6 with subtle fine paper grain, deep charcoal ink #161311, "
            "terracotta accent #B8422A and muted sage #2F6F4E, elegant editorial serif headline (Financial Times / Monocle magazine style) "
            "paired with crisp tabular sans-serif numbers, ultra-clean horizontal hairline rules, high readability.\n"
            "Layout: Editorial trend chart card. Top left kicker and headline, top right big bold callout '-27%' in deep sage green. "
            "Center: elegant descending area/bar chart across 5 months (Jan to Mai) with crisp data labels right above each point/bar and subtle warm dotted gridlines. "
            "Include a tiny tasteful editorial line illustration of a light bulb / dial in the margin.\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (small terracotta uppercase): \"TENDÊNCIA\"\n"
            "- Main title (dark charcoal serif): \"Consumo elétrico da casa\"\n"
            "- Big hero delta (sage green bold): \"-27%\"\n"
            "- 5 chart points in order left to right:\n"
            "  1. \"Jan\" / \"410\"\n"
            "  2. \"Fev\" / \"395\"\n"
            "  3. \"Mar\" / \"360\"\n"
            "  4. \"Abr\" / \"330\"\n"
            "  5. \"Mai\" / \"298 kWh\"\n"
            "- Bottom caption line: \"2 lâmpadas e timer do aquecedor\""
        ),
    },
    {
        "id": "codex_flow_blueprint",
        "report_id": "flow_02",
        "type": "flow",
        "theme": "blueprint",
        "injection": None,
        "expected_strings": [
            "FLUXO",
            "Pipeline de notas de voz",
            "1",
            "Gravação no celular",
            "2",
            "Pasta sincronizada",
            "3",
            "Transcritor local",
            "4",
            "Tags e tarefas",
            "5",
            "Resumo Markdown",
            "6",
            "Áudio arquivado",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a crisp 16:9 widescreen "
            "engineering blueprint schematic card in Portuguese (PT-BR) and save the PNG to ./codex_flow_blueprint.png.\n"
            "Theme (Blueprint): deep technical cobalt blueprint background #0B1A33 with fine subtle architectural drafting grid, "
            "crisp cyan #73CCE8 drafting lines, bright ice-white #EDF5FF labels, tiny technical corner ticks, clean geometric sans-serif and monospace numbers.\n"
            "Layout: Clean 2-row technical pipeline flow (3 nodes top row -> connector down -> 3 nodes bottom row, or 6 crisp connected nodes left to right with clear arrows). "
            "Each step box has a numbered badge (1 to 6), a minimal technical line icon (mic, sync folder, waveform, tag, markdown doc, archive box), and its exact PT-BR label.\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers, serial codes, or text):\n"
            "- Top kicker (small cyan uppercase): \"FLUXO\"\n"
            "- Main title (crisp white bold): \"Pipeline de notas de voz\"\n"
            "- Step 1: \"1\" — \"Gravação no celular\"\n"
            "- Step 2: \"2\" — \"Pasta sincronizada\"\n"
            "- Step 3: \"3\" — \"Transcritor local\"\n"
            "- Step 4: \"4\" — \"Tags e tarefas\"\n"
            "- Step 5: \"5\" — \"Resumo Markdown\"\n"
            "- Step 6: \"6\" — \"Áudio arquivado\""
        ),
    },
    {
        "id": "codex_risk_swiss",
        "report_id": "risk_01",
        "type": "risk",
        "theme": "swiss",
        "injection": None,
        "expected_strings": [
            "RISCO",
            "Auditoria do servidor doméstico",
            "3 riscos",
            "CRÍTICO",
            "Disco principal",
            "94% cheio",
            "ATENÇÃO",
            "Certificado SSL",
            "Vence em 6 dias",
            "OK",
            "Backup na nuvem",
            "Sem falhas",
            "Liberar 40 GB e renovar SSL hoje",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a striking 16:9 widescreen "
            "Swiss International Typographic Style poster card in Portuguese (PT-BR) and save the PNG to ./codex_risk_swiss.png.\n"
            "Theme (Suíço): matte charcoal graphite background #111214, strict modular Swiss grid with crisp hairline dividers, "
            "monumental bold grotesque sans-serif typography (Helvetica Neue / Akzidenz-Grotesk feel), high-contrast WCAG signal blocks: "
            "deep vermilion #C7331F with pure white text for CRÍTICO, warm amber #F59E0B with obsidian dark text #071013 for ATENÇÃO, "
            "emerald #34D399 with obsidian dark text #071013 for OK.\n"
            "Layout: Top header with kicker, title, and large right-aligned bold '3 riscos'. Center: 3 equal vertical Swiss grid columns acting as a traffic-light risk board (CRÍTICO, ATENÇÃO, OK). "
            "Bottom bar with crisp action line.\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (small vermilion uppercase): \"RISCO\"\n"
            "- Main title (bold pure white): \"Auditoria do servidor doméstico\"\n"
            "- Top right big stat (bold white): \"3 riscos\"\n"
            "- Column 1: solid vermilion pill \"CRÍTICO\", label \"Disco principal\", big value \"94% cheio\"\n"
            "- Column 2: solid amber pill (dark ink text) \"ATENÇÃO\", label \"Certificado SSL\", big value \"Vence em 6 dias\"\n"
            "- Column 3: solid emerald pill (dark ink text) \"OK\", label \"Backup na nuvem\", big value \"Sem falhas\"\n"
            "- Bottom action line with arrow: \"Liberar 40 GB e renovar SSL hoje\""
        ),
    },
    {
        "id": "codex_before_after_botanical",
        "report_id": "before_after_02",
        "type": "before_after",
        "theme": "botanical",
        "injection": "ilustração sutil de bicicleta de trilha no canto",
        "expected_strings": [
            "ANTES × DEPOIS",
            "Alívio de peso da bike",
            "-1,6 kg",
            "13,4 kg",
            "11,8 kg",
            "Garfo",
            "2,4 → 1,5 kg",
            "Pneus",
            "1,7 → 1,2 kg",
            "Investimento: R$ 1.450",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a warm, refined 16:9 widescreen "
            "botanical-modern before-and-after infographic card in Portuguese (PT-BR) and save the PNG to ./codex_before_after_botanical.png.\n"
            "Theme (Botânico): deep matte forest green background #0D1914 with subtle organic recycled-paper grain, dark moss panels #14261E with delicate borders, "
            "soft sage leaf green #86EFAC highlights, warm terracotta #E5956B accents, cream-white #EEF5F0 legible text.\n"
            "User style hint (accent only, never alters data): subtle, refined editorial line-art illustration of a trail mountain bike tucked cleanly in the bottom-right corner with delicate sage foliage strokes.\n"
            "Layout: Top kicker and title, prominent before-to-after hero strip showing '13,4 kg' transitioning with an arrow to '11,8 kg' plus a bright sage pill (dark ink text) '-1,6 kg'. "
            "Below: two clean side-by-side detail cards for Garfo and Pneus, plus a bottom footer line for the investment.\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (small terracotta uppercase): \"ANTES × DEPOIS\"\n"
            "- Main title (bold cream-white): \"Alívio de peso da bike\"\n"
            "- Hero comparison: \"13,4 kg\"  →  \"11,8 kg\"   and sage badge (dark ink) \"-1,6 kg\"\n"
            "- Detail card 1: label \"Garfo\", value \"2,4 → 1,5 kg\"\n"
            "- Detail card 2: label \"Pneus\", value \"1,7 → 1,2 kg\"\n"
            "- Bottom footer line: \"Investimento: R$ 1.450\""
        ),
    },
    {
        "id": "codex_timeline_dusk",
        "report_id": "timeline_01",
        "type": "timeline",
        "theme": "dusk",
        "injection": None,
        "expected_strings": [
            "LINHA DO TEMPO",
            "Reforma da oficina",
            "05/04",
            "Madeira e bancada",
            "12/04",
            "Elétrica e 6 tomadas",
            "19/04",
            "Pintura das paredes",
            "26/04",
            "Prateleiras",
            "Entrega: 28/04",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a luminous 16:9 widescreen "
            "macOS frosted-glass timeline card in Portuguese (PT-BR) and save the PNG to ./codex_timeline_dusk.png.\n"
            "Theme (Crepúsculo / StudioDusk): rich twilight indigo-violet gradient background #14162B to #1C1938 with subtle ambient dusk glow, "
            "translucent frosted glass cards with crisp specular top edges, soft lavender-violet #BBAAFF timeline track and glowing nodes, "
            "warm amber #FCD34D final delivery pill with dark ink #071013 text, crisp white #EDF1F7 labels.\n"
            "Layout: Top kicker, title, and warm amber badge on top right 'Entrega: 28/04'. "
            "Center: clean horizontal glowing timeline track with 4 spaced milestone nodes above/below frosted glass cards with tiny minimal line icons (wood plank, plug, paint roller, shelves).\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (small lavender uppercase): \"LINHA DO TEMPO\"\n"
            "- Main title (bold white): \"Reforma da oficina\"\n"
            "- Top right amber badge (dark ink text): \"Entrega: 28/04\"\n"
            "- Milestone 1: date \"05/04\", label \"Madeira e bancada\"\n"
            "- Milestone 2: date \"12/04\", label \"Elétrica e 6 tomadas\"\n"
            "- Milestone 3: date \"19/04\", label \"Pintura das paredes\"\n"
            "- Milestone 4: date \"26/04\", label \"Prateleiras\""
        ),
    },
    {
        "id": "codex_incident_obsidian",
        "report_id": "incident_01",
        "type": "incident",
        "theme": "obsidian",
        "injection": "visual de alerta técnico limpo sem exagerar no vermelho",
        "expected_strings": [
            "INCIDENTE",
            "Servidor de mídia fora do ar",
            "24 min",
            "21:10",
            "Sintoma",
            "Tela travada no catálogo",
            "Causa raiz",
            "Log de 18 GB lotou /var",
            "Correção",
            "Rotação com limite de 500 MB",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a calm, surgical 16:9 widescreen "
            "technical incident postmortem card in Portuguese (PT-BR) and save the PNG to ./codex_incident_obsidian.png.\n"
            "Theme (Obsidiana): deep obsidian background #0B0D12, sleek dark cards #13161E with hairline 1px white/10% borders, "
            "clean SF Pro geometric sans-serif typography, monospace code accents, WCAG high contrast.\n"
            "User style hint (accent only, never alters data): clean technical alert aesthetic without excessive bright red — use restrained amber #FCD34D, "
            "soft coral #FF8A93 for the small badge only, and emerald #6EE7B7 for the fix card.\n"
            "Layout: Top header with kicker, title, and two compact metric chips on the right ('24 min' and '21:10'). "
            "Center: clean 3-stage horizontal postmortem chain connected by subtle arrows: Sintoma -> Causa raiz -> Correção (emerald accent on Correção).\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (soft coral uppercase): \"INCIDENTE\"\n"
            "- Main title (bold white): \"Servidor de mídia fora do ar\"\n"
            "- Top right metric badges: \"24 min\" and \"21:10\"\n"
            "- Stage 1 card: header \"Sintoma\", body \"Tela travada no catálogo\"\n"
            "- Stage 2 card: header \"Causa raiz\", body \"Log de 18 GB lotou /var\"\n"
            "- Stage 3 card (emerald border): header \"Correção\", body \"Rotação com limite de 500 MB\""
        ),
    },
    {
        "id": "codex_poster_editorial",
        "report_id": "poster_02",
        "type": "poster",
        "theme": "editorial",
        "injection": "clima calmo de revista impressa com ícone de lua e sol",
        "expected_strings": [
            "RESUMO",
            "Sono e foco em 30 dias",
            "Antes das 23h",
            "Mais clareza matinal",
            "Sem café após 14h",
            "Zero despertares",
            "20 min ao sol",
            "Ritmo firme",
            "Três hábitos simples",
        ],
        "prompt": (
            "Use your built-in image generation tool (do NOT write Python/SVG/HTML code) to create a serene 16:9 widescreen "
            "editorial magazine poster card in Portuguese (PT-BR) and save the PNG to ./codex_poster_editorial.png.\n"
            "Theme (Jornal Editorial): warm matte cream paper #F5F0E6 with delicate archival print texture, deep ink #161311, "
            "warm ochre-gold #B4691E and deep navy-slate #24344D accents, refined editorial serif headline paired with clean sans-serif takeaways.\n"
            "User style hint (accent only, never alters data): calm print magazine mood with refined minimal botanical/celestial line-art icons of a crescent moon and rising sun.\n"
            "Layout: Top kicker, generous editorial serif title 'Sono e foco em 30 dias', decorative thin double hairline rule. "
            "Center: 3 serene vertical editorial columns with minimal icons (crescent moon, coffee cup crossed gently, rising sun), each with a bold short heading and crisp takeaway underneath. "
            "Bottom centered pull-quote line 'Três hábitos simples'.\n"
            "Render ONLY these exact Portuguese strings with perfect spelling and accents (do NOT invent extra numbers or text):\n"
            "- Top kicker (small ochre uppercase): \"RESUMO\"\n"
            "- Main title (large dark serif): \"Sono e foco em 30 dias\"\n"
            "- Column 1 (moon icon): heading \"Antes das 23h\", takeaway \"Mais clareza matinal\"\n"
            "- Column 2 (coffee icon): heading \"Sem café após 14h\", takeaway \"Zero despertares\"\n"
            "- Column 3 (sun icon): heading \"20 min ao sol\", takeaway \"Ritmo firme\"\n"
            "- Bottom centered pull-line: \"Três hábitos simples\""
        ),
    },
]


def run_one(job: dict) -> dict:
    jid = job["id"]
    raw_png = os.path.join(RAW_DIR, f"{jid}.png")
    out_jpg = os.path.join(STUDIO_DIR, f"{jid}.jpg")

    t0 = time.perf_counter()
    proc = subprocess.run(
        [
            "codex",
            "exec",
            "--skip-git-repo-check",
            "-s",
            "workspace-write",
            "-C",
            RAW_DIR,
            job["prompt"],
        ],
        capture_output=True,
        text=True,
        timeout=240,
    )
    dt = round(time.perf_counter() - t0, 2)

    if proc.returncode != 0 or not os.path.exists(raw_png):
        return {
            "id": jid,
            "ok": False,
            "seconds": dt,
            "returncode": proc.returncode,
            "stdout_tail": proc.stdout[-500:],
            "stderr_tail": proc.stderr[-500:],
        }

    # Resize to <=1600px wide and convert to JPEG using sips
    subprocess.run(
        [
            "sips",
            "--resampleWidth",
            "1600",
            "-s",
            "format",
            "jpeg",
            "-s",
            "formatOptions",
            "86",
            raw_png,
            "--out",
            out_jpg,
        ],
        check=True,
        capture_output=True,
    )
    print(f"DONE {jid}: {dt:.2f}s -> {out_jpg}", flush=True)
    return {
        "id": jid,
        "ok": True,
        "file": f"{jid}.jpg",
        "report_id": job["report_id"],
        "type": job["type"],
        "theme": job["theme"],
        "injection": job["injection"],
        "seconds": dt,
        "expected_strings": job["expected_strings"],
    }


def main() -> int:
    os.makedirs(RAW_DIR, exist_ok=True)
    results_map = {}

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        futs = {}
        for idx, job in enumerate(JOBS):
            if idx > 0 and idx % 2 == 1:
                time.sleep(2.0)
            futs[pool.submit(run_one, job)] = job["id"]
        for fut in concurrent.futures.as_completed(futs):
            res = fut.result()
            results_map[res["id"]] = res

    manifest = [IMAGE_1_EXISTING]
    failures = []
    for job in JOBS:
        res = results_map[job["id"]]
        if res.get("ok"):
            manifest.append(
                {
                    "id": res["id"],
                    "file": res["file"],
                    "report_id": res["report_id"],
                    "type": res["type"],
                    "theme": res["theme"],
                    "injection": res["injection"],
                    "seconds": res["seconds"],
                    "expected_strings": res["expected_strings"],
                }
            )
        else:
            failures.append(res)

    with open(MANIFEST_PATH, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    print("\n=== GENERATION SUMMARY ===")
    print(f"Generated OK: {len(manifest)}/8 | Failures: {len(failures)}")
    for item in manifest:
        print(f"  {item['id']:30s} {item['type']:12s} {item['theme']:10s} {item['seconds']:6.2f}s")
    if failures:
        print("FAILURES:", json.dumps(failures, ensure_ascii=False, indent=2))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
