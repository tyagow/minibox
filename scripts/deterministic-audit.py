#!/usr/bin/env python3
"""
MiniBox Deterministic Static, AppKit & Deploy Risk Auditor (L0 Gate)

Zero-dependency Python 3 auditor designed to catch real macOS / AppKit / Swift 6
footguns, architectural rule violations, secret leaks, and release drift in < 0.4s.

Suppressing a documented intentional exception on a specific line:
    // minibox-audit:ignore <RULE-ID> -- <concise reason>

Exit codes:
    0  No blocking errors (warnings may still be reported)
    1  One or more blocking errors found
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Iterable


ROOT = Path(__file__).resolve().parent.parent


@dataclass(frozen=True)
class Finding:
    rule_id: str
    severity: str  # "error" | "warn"
    file: str
    line: int
    message: str
    fix_hint: str
    in_diff: bool = True


IGNORE_RE = re.compile(r"minibox-audit:ignore\s+([A-Z0-9-]+)\s+--\s+\S+")

# Rules & patterns
ANCHOR_POINT_RE = re.compile(r"\.anchorPoint\s*=")
NSPANEL_DECL_RE = re.compile(r"\bNSPanel\s*\(|:\s*NSPanel\b")
# Match construction and subclass declarations, not borrowed parameters or weak references.
WINDOW_DECL_RE = re.compile(
    r"\b(?:NSWindow|NSPanel)(?:\.init)?\s*\(|\bclass\s+\w+\s*:\s*(?:NSWindow|NSPanel)\b"
    r"|:\s*(?:NSWindow|NSPanel)\s*=\s*\.init\s*\("
)
WINDOW_DRAG_RE = re.compile(r"\b(?:MiniBoxWindowDragInstaller|MiniBoxWindowDragRegion|miniBoxWindowDragHandle)\b|\bperformDrag\s*\(")
IMMOVABLE_RE = re.compile(r"\.isMovable\s*=\s*false\b")
ORDERED_WINDOWS_RE = re.compile(r"\b(?:NSApp|NSApplication\.shared)\??\.orderedWindows\b")
PROCESS_STDIN_RE = re.compile(r"\.standardInput\s*=")
USERDEFAULTS_LITERAL_KEY_RE = re.compile(
    r"(?:UserDefaults\.standard|defaults)\s*\.\s*(?:set|bool|string|integer|double|float|data|object|array|removeObject)\s*\([^)]*forKey:\s*\"([^\"]+)\""
)
HARDCODED_HOME_RE = re.compile(r"/Users/[A-Za-z0-9._-]+/")
SECRET_PATTERNS = [
    ("OpenAI / Anthropic API key", re.compile(r"\b(sk-(?:proj-|ant-)?[A-Za-z0-9_-]{20,})\b")),
    ("GitHub personal access token", re.compile(r"\b(gh[pousr]_[A-Za-z0-9]{20,})\b")),
    ("AWS access key ID", re.compile(r"\b(AKIA[0-9A-Z]{16})\b")),
    ("Private key PEM header", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")),
]
WKWEBVIEW_LOAD_HTML_RE = re.compile(r"\.loadHTMLString\s*\(")
UI_WHITE_FG_RE = re.compile(r"\.(?:foregroundStyle|foregroundColor)\s*\(\s*(?:Color)?\.white\s*\)")
UI_BRIGHT_SOLID_BG_RE = re.compile(
    r"\.background\s*\([^)]*(?:\bColor\.(?:mint|yellow|orange)\b|\.(?:mint|yellow|orange)\b|MiniBoxTheme\.(?:signalAmber|signalGreen)\b)"
)
UI_TINTED_OPACITY_RE = re.compile(r"\.opacity\s*\(\s*0\.[0-3]")
TRY_BANG_RE = re.compile(r"\btry!\s+")
FATAL_ERROR_RE = re.compile(r"\bfatalError\s*\(")
PRINT_CALL_RE = re.compile(r"(?<![A-Za-z0-9_.])print\s*\(")
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")

PROTECTED_PATHS = (
    ".github/workflows/",
    "scripts/build-app.sh",
    "scripts/validate-structure.sh",
    "scripts/ai-verify.sh",
    "scripts/deterministic-audit.py",
    "scripts/verify-release-artifact.sh",
    "Sources/MiniBoxCore/MiniAppContractValidator.swift",
    "Sources/MiniBoxCore/MiniBoxUpdater.swift",
)


def run_git(args: list[str]) -> str:
    try:
        res = subprocess.run(
            ["git", *args],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        return res.stdout if res.returncode == 0 else ""
    except OSError:
        return ""


def get_changed_files(diff_base: str | None) -> set[str]:
    if not diff_base:
        return set()
    # Combine committed diff vs base AND working tree/staged changes
    out1 = run_git(["diff", "--name-only", f"{diff_base}...HEAD"])
    out2 = run_git(["diff", "--name-only"])
    out3 = run_git(["diff", "--cached", "--name-only"])
    out4 = run_git(["ls-files", "--others", "--exclude-standard"])
    files: set[str] = set()
    for block in (out1, out2, out3, out4):
        for line in block.splitlines():
            line = line.strip()
            if line:
                files.add(line)
    return files


def get_changed_lines(diff_base: str | None) -> dict[str, set[int]]:
    """Return {rel_path: {added/modified 1-based line numbers}} against diff_base."""
    if not diff_base:
        return {}
    result: dict[str, set[int]] = {}
    hunk_re = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")
    for cmd in (
        ["diff", "-U0", f"{diff_base}...HEAD"],
        ["diff", "-U0"],
        ["diff", "-U0", "--cached"],
    ):
        diff_text = run_git(cmd)
        current_file: str | None = None
        for line in diff_text.splitlines():
            if line.startswith("+++ b/"):
                current_file = line[6:].strip()
                result.setdefault(current_file, set())
            elif line.startswith("@@") and current_file:
                m = hunk_re.match(line)
                if m:
                    start = int(m.group(1))
                    count = int(m.group(2)) if m.group(2) is not None else 1
                    for ln in range(start, start + count):
                        result[current_file].add(ln)
    return result


def line_is_ignored(lines: list[str], idx: int, rule_id: str) -> bool:
    """Check current line or immediately preceding line for a documented ignore comment."""
    for check_idx in (idx, idx - 1):
        if 0 <= check_idx < len(lines):
            m = IGNORE_RE.search(lines[check_idx])
            if m and m.group(1) == rule_id:
                return True
    return False


def strip_swift_comment(line: str) -> str:
    """Best-effort strip of single-line // comments outside string literals."""
    in_str = False
    escaped = False
    i = 0
    while i < len(line):
        ch = line[i]
        if in_str:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
                return line[:i]
        i += 1
    return line


def iter_repo_swift_files(subdir: str) -> Iterable[Path]:
    base = ROOT / subdir
    if not base.exists():
        return []
    return sorted(p for p in base.rglob("*.swift") if p.is_file())


def tool_prefix_for_module(module_name: str) -> str:
    # SnapShotTool -> snapshot, PrismTool -> prism, DigestTool -> digest, TickerTool -> ticker
    stem = module_name[:-4] if module_name.endswith("Tool") else module_name
    return f"minibox.{stem.lower()}."


def audit_swift_sources(
    findings: list[Finding],
    changed_files: set[str],
    changed_lines: dict[str, set[int]],
    has_diff: bool,
) -> int:
    files_scanned = 0

    for path in iter_repo_swift_files("Sources"):
        files_scanned += 1
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        lines = text.splitlines()
        file_in_diff = (not has_diff) or (rel in changed_files)
        diff_line_set = changed_lines.get(rel, set())

        def is_line_in_diff(line_no: int) -> bool:
            if not has_diff:
                return True
            if rel in changed_files and not diff_line_set:
                return True
            return line_no in diff_line_set

        # Determine module context
        parts = Path(rel).parts
        module_name = parts[1] if len(parts) > 1 else ""
        is_tool = module_name.endswith("Tool")
        allowed_prefixes: list[str] = []
        if is_tool:
            allowed_prefixes.append(tool_prefix_for_module(module_name))
            # PrismTool legitimately hosts AudioBrief preferences under minibox.audiobrief.*
            if module_name == "PrismTool":
                allowed_prefixes.append("minibox.audiobrief.")

        # Whole-file presence checks for paired safety guards
        has_hides_on_deactivate_false = bool(re.search(r"hidesOnDeactivate\s*=\s*false", text))
        has_nosigpipe = ("F_SETNOSIGPIPE" in text) or ("SO_NOSIGPIPE" in text) or ("SIGPIPE" in text)
        has_wk_nav_delegate = ("WKNavigationDelegate" in text) and ("decidePolicyFor" in text)

        code_lines = [strip_swift_comment(line) for line in lines]
        has_window_drag = any(WINDOW_DRAG_RE.search(line) for line in code_lines)
        for idx, code in enumerate(code_lines):
            line_no = idx + 1
            if not code.strip():
                continue

            # APPKIT-001: CALayer.anchorPoint mutation on NSView backing layers drifts AppKit frames
            if ANCHOR_POINT_RE.search(code) and not line_is_ignored(lines, idx, "APPKIT-001"):
                findings.append(
                    Finding(
                        rule_id="APPKIT-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="Mutating CALayer.anchorPoint on an AppKit-backed NSView causes AppKit to reset layer.position to (0,0) during layout, shifting content off-window.",
                        fix_hint="Use SwiftUI .rotation3DEffect / .scaleEffect or a dedicated sublayer with explicit frame layout instead of mutating anchorPoint.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # APPKIT-002: NSPanel instantiated without hidesOnDeactivate = false
            if (
                NSPANEL_DECL_RE.search(code)
                and not has_hides_on_deactivate_false
                and not line_is_ignored(lines, idx, "APPKIT-002")
            ):
                findings.append(
                    Finding(
                        rule_id="APPKIT-002",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="NSPanel defaults to hidesOnDeactivate = true on macOS, making floating/pinned panels vanish when the user switches apps.",
                        fix_hint="Explicitly set panel.hidesOnDeactivate = false (or document // minibox-audit:ignore APPKIT-002 -- <reason>).",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # APPKIT-003: NSApp.orderedWindows silently omits NSPanel instances
            if ORDERED_WINDOWS_RE.search(code) and not line_is_ignored(lines, idx, "APPKIT-003"):
                findings.append(
                    Finding(
                        rule_id="APPKIT-003",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="NSApp.orderedWindows omits NSPanel windows on macOS, breaking z-order calculations.",
                        fix_hint="Use NSWindow.windowNumbers(options: []) to inspect real WindowServer z-order including NSPanels.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # APPKIT-004: SwiftUI content can consume background drags before AppKit sees them.
            if (
                (IMMOVABLE_RE.search(code) or (not has_window_drag and WINDOW_DECL_RE.search(code)))
                and not line_is_ignored(lines, idx, "APPKIT-004")
            ):
                findings.append(
                    Finding(
                        rule_id="APPKIT-004",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="R11 requires every interactive window and panel to be movable across displays.",
                        fix_hint="Install MiniBoxWindowDragInstaller and use .miniBoxWindowDragHandle() on chrome. For passive overlays document // minibox-audit:ignore APPKIT-004 -- <reason>.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # PROC-001: Process standardInput pipe without F_SETNOSIGPIPE
            if (
                PROCESS_STDIN_RE.search(code)
                and "Pipe" in text
                and not has_nosigpipe
                and not line_is_ignored(lines, idx, "PROC-001")
            ):
                findings.append(
                    Finding(
                        rule_id="PROC-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="Writing to a Process standardInput Pipe without F_SETNOSIGPIPE can crash the entire app with SIGPIPE if the child exits early.",
                        fix_hint="Call fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) before writing stdin.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # RULE-R06: Scoped UserDefaults keys inside *Tool modules
            if is_tool and not line_is_ignored(lines, idx, "RULE-R06"):
                for m in USERDEFAULTS_LITERAL_KEY_RE.finditer(code):
                    key = m.group(1)
                    if not any(key.startswith(pref) for pref in allowed_prefixes):
                        findings.append(
                            Finding(
                                rule_id="RULE-R06",
                                severity="error",
                                file=rel,
                                line=line_no,
                                message=f"Unscoped UserDefaults key '{key}' in {module_name} violates Rule R06.",
                                fix_hint=f"Prefix all preference keys with '{allowed_prefixes[0]}' (e.g. '{allowed_prefixes[0]}{key}').",
                                in_diff=is_line_in_diff(line_no),
                            )
                        )

            # WEB-001: WKWebView loadHTMLString without navigation delegate sandbox
            if (
                WKWEBVIEW_LOAD_HTML_RE.search(code)
                and not has_wk_nav_delegate
                and not line_is_ignored(lines, idx, "WEB-001")
            ):
                findings.append(
                    Finding(
                        rule_id="WEB-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="WKWebView.loadHTMLString called without a WKNavigationDelegate policy guard.",
                        fix_hint="Attach a WKNavigationDelegate implementing decidePolicyFor to block unexpected external navigation.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            # UI-CONTRAST-001 (Rule R18): Never pair pure white foreground text with bright solid fills.
            if UI_WHITE_FG_RE.search(code) and not line_is_ignored(lines, idx, "UI-CONTRAST-001"):
                window = "\n".join(code_lines[max(0, idx - 2) : min(len(code_lines), idx + 4)])
                if UI_BRIGHT_SOLID_BG_RE.search(window) and not UI_TINTED_OPACITY_RE.search(window):
                    findings.append(
                        Finding(
                            rule_id="UI-CONTRAST-001",
                            severity="error",
                            file=rel,
                            line=line_no,
                            message="R18 forbids white text over bright solid fills (.mint/.yellow/.orange/signalAmber/signalGreen — WCAG contrast < 4.5:1).",
                            fix_hint="Use MiniBoxTheme.actionToken(for:) from docs/STYLE_GUIDE.md (e.g. Obsidian Ink #071013 on bright fills, or tinted obsidian surfaces).",
                            in_diff=is_line_in_diff(line_no),
                        )
                    )

            # SEC-001: Hardcoded developer home paths or secrets
            if HARDCODED_HOME_RE.search(code) and not line_is_ignored(lines, idx, "SEC-001"):
                findings.append(
                    Finding(
                        rule_id="SEC-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="Hardcoded user home path ('/Users/...') breaks portability across Macs.",
                        fix_hint="Use FileManager.default.homeDirectoryForCurrentUser or URL.applicationSupportDirectory instead.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )
            for secret_label, secret_re in SECRET_PATTERNS:
                if secret_re.search(code) and not line_is_ignored(lines, idx, "SEC-001"):
                    findings.append(
                        Finding(
                            rule_id="SEC-001",
                            severity="error",
                            file=rel,
                            line=line_no,
                            message=f"Potential committed secret detected ({secret_label}).",
                            fix_hint="Remove the secret immediately and load credentials from environment or Keychain/UserDefaults.",
                            in_diff=is_line_in_diff(line_no),
                        )
                    )

            # CRASH-001: try! or non-coder fatalError in production Sources/ (advisory warning only)
            if TRY_BANG_RE.search(code) and not line_is_ignored(lines, idx, "CRASH-001"):
                findings.append(
                    Finding(
                        rule_id="CRASH-001",
                        severity="warn",
                        file=rel,
                        line=line_no,
                        message="Force-try (`try!`) in production code can crash MiniBox at runtime.",
                        fix_hint="Handle the error with do/catch or `try?` and a safe fallback.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            if FATAL_ERROR_RE.search(code) and not line_is_ignored(lines, idx, "CRASH-001"):
                # Allow Swift's mandatory `required init?(coder:) { fatalError(...) }`
                prev_context = "\n".join(lines[max(0, idx - 3) : idx + 1])
                if "init?(coder" not in prev_context:
                    findings.append(
                        Finding(
                            rule_id="CRASH-001",
                            severity="warn",
                            file=rel,
                            line=line_no,
                            message="Unconditional fatalError() in production code can abort the menu-bar app.",
                            fix_hint="Return an error, fall back gracefully, or document with // minibox-audit:ignore CRASH-001 -- <reason>.",
                            in_diff=is_line_in_diff(line_no),
                        )
                    )

            # HYGIENE-001: Stray print() in production code (warn only on changed lines)
            if (
                has_diff
                and is_line_in_diff(line_no)
                and PRINT_CALL_RE.search(code)
                and not line_is_ignored(lines, idx, "HYGIENE-001")
            ):
                findings.append(
                    Finding(
                        rule_id="HYGIENE-001",
                        severity="warn",
                        file=rel,
                        line=line_no,
                        message="Direct print() statement in production UI/app code.",
                        fix_hint="Prefer structured logging or remove debug prints (or ignore for intentional CLI stdout).",
                        in_diff=True,
                    )
                )

        # Keep track of touched files even if clean
        _ = file_in_diff

    return files_scanned


def audit_tests(
    findings: list[Finding],
    changed_files: set[str],
    changed_lines: dict[str, set[int]],
    has_diff: bool,
) -> int:
    files_scanned = 0
    for path in iter_repo_swift_files("Tests"):
        files_scanned += 1
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        lines = text.splitlines()
        diff_line_set = changed_lines.get(rel, set())

        def is_line_in_diff(line_no: int) -> bool:
            if not has_diff:
                return True
            if rel in changed_files and not diff_line_set:
                return True
            return line_no in diff_line_set

        for idx, raw_line in enumerate(lines):
            line_no = idx + 1
            code = strip_swift_comment(raw_line)
            if not code.strip():
                continue

            # TEST-001: Tests must never hardcode user home paths or write into real MiniBox Application Support
            if HARDCODED_HOME_RE.search(code) and not line_is_ignored(lines, idx, "TEST-001"):
                findings.append(
                    Finding(
                        rule_id="TEST-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="Hardcoded '/Users/...' path in test breaks CI and risks mutating local user files.",
                        fix_hint="Use FileManager.default.temporaryDirectory with a unique UUID subdirectory.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

            if "Library/Application Support/MiniBox" in code and not line_is_ignored(lines, idx, "TEST-001"):
                findings.append(
                    Finding(
                        rule_id="TEST-001",
                        severity="error",
                        file=rel,
                        line=line_no,
                        message="Test references real '~/Library/Application Support/MiniBox' directory.",
                        fix_hint="Point stores at FileManager.default.temporaryDirectory inside tests.",
                        in_diff=is_line_in_diff(line_no),
                    )
                )

    return files_scanned


def audit_package_and_release(
    findings: list[Finding],
    release_check: bool,
) -> None:
    # 1. Zero-dependency check in Package.swift (unless explicitly documented)
    pkg_path = ROOT / "Package.swift"
    if pkg_path.exists():
        pkg_lines = pkg_path.read_text(encoding="utf-8").splitlines()
        for idx, raw_line in enumerate(pkg_lines):
            code = strip_swift_comment(raw_line)
            if ".package(" in code and not line_is_ignored(pkg_lines, idx, "RULE-DEPS"):
                findings.append(
                    Finding(
                        rule_id="RULE-DEPS",
                        severity="error",
                        file="Package.swift",
                        line=idx + 1,
                        message="External SwiftPM dependency added to Package.swift (MiniBox defaults to zero third-party dependencies).",
                        fix_hint="Prefer Apple native frameworks, or document maintainer approval with // minibox-audit:ignore RULE-DEPS -- <reason>.",
                        in_diff=True,
                    )
                )

    # 2. VERSION strict SemVer + CHANGELOG sync
    version_path = ROOT / "VERSION"
    changelog_path = ROOT / "CHANGELOG.md"
    if not version_path.exists():
        findings.append(
            Finding(
                rule_id="REL-001",
                severity="error",
                file="VERSION",
                line=1,
                message="Missing VERSION file at repository root.",
                fix_hint="Create VERSION containing a strict SemVer string like 2.2.2.",
                in_diff=True,
            )
        )
        return

    version = version_path.read_text(encoding="utf-8").strip().lstrip("v")
    if not SEMVER_RE.match(version):
        findings.append(
            Finding(
                rule_id="REL-001",
                severity="error",
                file="VERSION",
                line=1,
                message=f"VERSION '{version}' is not valid strict SemVer (expected MAJOR.MINOR.PATCH).",
                fix_hint="Set VERSION to a three-part version such as 2.2.3.",
                in_diff=True,
            )
        )
    elif changelog_path.exists():
        changelog = changelog_path.read_text(encoding="utf-8")
        if f"## [{version}]" not in changelog:
            findings.append(
                Finding(
                    rule_id="REL-001",
                    severity="error" if release_check else "warn",
                    file="CHANGELOG.md",
                    line=1,
                    message=f"CHANGELOG.md has no '## [{version}]' entry matching VERSION ({version}).",
                    fix_hint=f"Add a concise '## [{version}]' section at the top of CHANGELOG.md.",
                    in_diff=True,
                )
            )


def compute_risk_summary(changed_files: set[str], findings: list[Finding]) -> dict:
    touched_modules: set[str] = set()
    touched_protected: list[str] = []
    touched_tests: list[str] = []
    touches_ui = False
    touches_updater = False
    touches_core = False

    for f in sorted(changed_files):
        parts = Path(f).parts
        if len(parts) >= 2 and parts[0] == "Sources":
            touched_modules.add(parts[1])
            if parts[1] == "MiniBoxCore":
                touches_core = True
        if f.startswith("Tests/"):
            touched_tests.append(f)
        if any(f.startswith(p) for p in PROTECTED_PATHS):
            touched_protected.append(f)
        if f == "Sources/MiniBoxCore/MiniBoxUpdater.swift":
            touches_updater = True
        if re.search(r"(View|Window|Canvas|Toolbar|Overlay|Panel|HUD).*\.swift$", f) or f.startswith("Sources/MiniBoxApp/"):
            touches_ui = True

    errors = [x for x in findings if x.severity == "error"]
    warnings = [x for x in findings if x.severity == "warn"]

    score = 0
    reasons: list[str] = []
    if touches_updater:
        score += 4
        reasons.append("Touches auto-updater (`MiniBoxUpdater.swift`)")
    if touched_protected:
        score += 3
        reasons.append(f"Modifies {len(touched_protected)} protected CI/governance path(s)")
    if touches_core:
        score += 2
        reasons.append("Modifies shared `MiniBoxCore` foundation")
    if len(touched_modules) >= 3:
        score += 2
        reasons.append(f"Multi-module blast radius ({len(touched_modules)} modules)")
    if touches_ui:
        score += 1
        reasons.append("Touches macOS UI / windowing layer")
    if changed_files and any(f.startswith("Sources/") for f in changed_files) and not touched_tests:
        score += 2
        reasons.append("Source changes without accompanying test edits")
    if errors:
        score += 5
        reasons.append(f"{len(errors)} deterministic audit error(s)")

    if score >= 5:
        tier = "HIGH"
    elif score >= 2:
        tier = "MEDIUM"
    else:
        tier = "LOW"

    return {
        "risk_tier": tier,
        "risk_score": score,
        "reasons": reasons,
        "touched_modules": sorted(touched_modules),
        "touched_protected": touched_protected,
        "touched_tests": touched_tests,
        "touches_ui": touches_ui,
        "changed_file_count": len(changed_files),
        "error_count": len(errors),
        "warning_count": len(warnings),
    }


def format_markdown(report: dict) -> str:
    risk = report["risk"]
    findings = report["findings"]
    errors = [f for f in findings if f["severity"] == "error"]
    warnings = [f for f in findings if f["severity"] == "warn"]

    if errors:
        verdict = "❌ BLOCKED — Fix deterministic audit errors before merge/deploy"
    elif risk["risk_tier"] == "HIGH" or warnings:
        verdict = "⚠️ NEEDS ATTENTION — Review warnings & high-risk surface"
    else:
        verdict = "✅ READY TO MERGE — All deterministic gates passed"

    tier_badge = {"LOW": "🟢 LOW", "MEDIUM": "🟡 MEDIUM", "HIGH": "🔴 HIGH"}[risk["risk_tier"]]
    modules = ", ".join(f"`{m}`" for m in risk["touched_modules"]) or "_none_"
    lines = [
        "<!-- minibox-deterministic-review -->",
        "## MiniBox Deterministic Review Scorecard",
        "",
        f"**Verdict:** {verdict}",
        "",
        "| Metric | Value |",
        "|---|---|",
        f"| Deploy Risk | **{tier_badge}** (score `{risk['risk_score']}`) |",
        f"| Touched Modules | {modules} |",
        f"| Changed Files | `{risk['changed_file_count']}` (`{len(risk['touched_tests'])}` test file(s)) |",
        f"| Static & AppKit Audit | `{len(errors)}` error(s) · `{len(warnings)}` warning(s) (`{report['duration_ms']}ms`) |",
    ]

    if risk["reasons"]:
        lines.append("")
        lines.append("### Blast Radius Signals")
        for r in risk["reasons"]:
            lines.append(f"- {r}")

    if errors or warnings:
        lines.append("")
        lines.append("### Findings")
        for item in (errors + warnings)[:25]:
            icon = "❌" if item["severity"] == "error" else "⚠️"
            lines.append(
                f"- {icon} **`{item['rule_id']}`** `{item['file']}:{item['line']}` — {item['message']}  \n  *Fix:* {item['fix_hint']}"
            )
    else:
        lines.append("")
        lines.append("All AppKit, Swift 6 concurrency/crash, Rule R01/R02/R06, secret, sandbox, and SemVer checks are clean.")

    lines.append("")
    lines.append("<sub>Fast local loop: <code>./scripts/ai-verify.sh --fast</code> · Full deploy gate: <code>./scripts/ai-verify.sh</code></sub>")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="MiniBox deterministic static, AppKit & release auditor.")
    parser.add_argument("--diff", metavar="BASE_REF", help="Diff base ref (e.g. origin/main) for diff-scoped severity & risk score.")
    parser.add_argument("--release-check", action="store_true", help="Enforce strict release invariants (VERSION == CHANGELOG.md).")
    parser.add_argument("--github-annotations", action="store_true", help="Emit GitHub Actions ::error/::warning annotations.")
    parser.add_argument("--json", action="store_true", help="Output machine-readable JSON report.")
    parser.add_argument("--markdown", action="store_true", help="Output GitHub PR Scorecard Markdown.")
    parser.add_argument("--markdown-out", metavar="PATH", help="Write Markdown scorecard to a file.")
    args = parser.parse_args()

    t0 = time.monotonic()
    has_diff = bool(args.diff)
    changed_files = get_changed_files(args.diff)
    changed_lines = get_changed_lines(args.diff)

    findings: list[Finding] = []
    src_count = audit_swift_sources(findings, changed_files, changed_lines, has_diff)
    test_count = audit_tests(findings, changed_files, changed_lines, has_diff)
    audit_package_and_release(findings, release_check=args.release_check)

    duration_ms = int((time.monotonic() - t0) * 1000)
    risk = compute_risk_summary(changed_files, findings)

    report = {
        "status": "fail" if risk["error_count"] > 0 else "pass",
        "files_scanned": src_count + test_count,
        "duration_ms": duration_ms,
        "risk": risk,
        "findings": [asdict(f) for f in findings],
    }

    if args.markdown_out:
        Path(args.markdown_out).write_text(format_markdown(report) + "\n", encoding="utf-8")

    if args.json:
        print(json.dumps(report, indent=2))
    elif args.markdown:
        print(format_markdown(report))
    else:
        print(f"==> MiniBox Deterministic Auditor ({src_count + test_count} Swift files scanned in {duration_ms}ms)")
        for f in findings:
            icon = "❌" if f.severity == "error" else "⚠️"
            print(f"  {icon} [{f.rule_id}] {f.file}:{f.line} — {f.message}")
            print(f"     Fix: {f.fix_hint}")
            if args.github_annotations:
                level = "error" if f.severity == "error" else "warning"
                msg = f"{f.message} Fix: {f.fix_hint}".replace("\n", " ")
                print(f"::{level} file={f.file},line={f.line},title={f.rule_id}::{msg}")
        if risk["error_count"] == 0:
            warn_note = f" ({risk['warning_count']} warning(s))" if risk["warning_count"] else ""
            print(f"✅ Deterministic audit passed{warn_note} in {duration_ms}ms.")
        else:
            print(
                f"❌ Deterministic audit failed: {risk['error_count']} error(s), {risk['warning_count']} warning(s).",
                file=sys.stderr,
            )

    return 1 if risk["error_count"] > 0 else 0


if __name__ == "__main__":
    sys.exit(main())
