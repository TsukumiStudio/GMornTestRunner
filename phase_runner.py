"""Select Godot test phases and collect structured test results."""

from collections import deque
import os
import subprocess
import tempfile
from pathlib import Path
import re


RESULT = re.compile(
    r"^  (\S+)\s+(OK|失敗\(exit=\d+\)|実行時エラー|時間切れ\(\d+s\)|見つからない\([^)]*\))"
    r"(?:\s+\(\d+s\))?\s*$"
)


def read_manifest(root, phase_sections, *, test_dir="tests", suffix="_test.gd"):
    """Read a phase-annotated suite and check that every test is assigned."""
    section = phase = None
    entries = []
    seen = set()
    for number, raw in enumerate((root / test_dir / "tests.conf").read_text().splitlines(), 1):
        line = raw.strip()
        if not line:
            continue
        if line.startswith("# phase:"):
            marker = re.fullmatch(r"# phase: ([a-z_]+)", line)
            if not marker:
                raise ValueError(f"tests.conf:{number}: 不正なphase指定: {line}")
            phase = marker[1]
            if phase not in phase_sections:
                raise ValueError(f"tests.conf:{number}: 不明なphase: {phase}")
            continue
        if line.startswith("#"):
            continue
        if line.startswith("["):
            if line not in {f"[{name}]" for name in set(phase_sections.values())}:
                raise ValueError(f"tests.conf:{number}: 不明なsection: {line}")
            section = line[1:-1]
            continue
        name = line.split("#", 1)[0].strip()
        if not re.fullmatch(r"[a-z0-9_]+", name):
            raise ValueError(f"tests.conf:{number}: 不正なテスト名: {line}")
        if not phase or not section:
            raise ValueError(f"tests.conf:{number}: phase/section がない: {name}")
        if phase_sections[phase] != section:
            raise ValueError(f"tests.conf:{number}: {name} のphase {phase}とsection {section}が不一致")
        if name in seen:
            raise ValueError(f"tests.conf:{number}: 重複したテスト: {name}")
        if not (root / test_dir / f"{name}{suffix}").is_file():
            raise ValueError(f"tests.conf:{number}: テストファイルがない: {name}")
        seen.add(name)
        entries.append((section, phase, name))
    unlisted = {path.name.removesuffix(suffix) for path in (root / test_dir).glob(f"*{suffix}")} - seen
    if unlisted:
        raise ValueError(f"tests.conf に未登録: {', '.join(sorted(unlisted))}")
    if not entries:
        raise ValueError("tests.conf にテストがない")
    return entries


def selected_manifest(entries, phase):
    selected = [(section, name) for section, item_phase, name in entries if item_phase == phase]
    if not selected:
        raise ValueError(f"phase {phase} にテストがない")
    lines = []
    current_section = None
    for section, name in selected:
        if section != current_section:
            lines.append(f"[{section}]")
            current_section = section
        lines.append(name)
    return "\n".join(lines) + "\n", [name for _, name in selected]


def read_results(lines, names, *, echo=None):
    """Return status and details keyed by test name, including boot when present."""
    expected = set(names) | {"boot"}
    results = {}
    current = None
    for line in lines:
        if echo is not None:
            echo(line)
        match = RESULT.fullmatch(line.rstrip("\r\n"))
        if match and match[1] in expected:
            name, status = match.groups()
            if name in results:
                results[name] = ("重複した結果", ["runnerが同じ結果を複数回出力"])
            else:
                results[name] = (status, [])
            current = name
        elif current and line.startswith("      "):
            detail = line.strip()
            if detail.startswith("ログ:"):
                try:
                    with Path(detail.removeprefix("ログ:").strip()).open(errors="replace") as log:
                        tail = deque((item.strip() for item in log if item.strip() and not item.startswith("Godot Engine ")), maxlen=12)
                    results[current][1].extend(item for item in tail if item not in results[current][1])
                except OSError as error:
                    results[current][1].append(f"詳細ログを読めない: {error.strerror}")
            elif detail:
                results[current][1].append(detail)
        else:
            current = None
    return results


def timed_out(name, status):
    # 起動確認は時間切れでも「失敗(exit=124)」と出る（runner の run_limited が 124 で抜ける）。
    return status.startswith("時間切れ") or name == "boot" and status == "失敗(exit=124)"

def run_manifest(root, command, manifest, names, *, echo=None):
    """Run a selected manifest with the consumer's runner and settings."""
    with tempfile.TemporaryDirectory(prefix="gmorn-phase-") as directory:
        path = Path(directory) / "tests.conf"
        path.write_text(manifest)
        settings = dict(os.environ, GMORN_TEST_MANIFEST=str(path))
        with subprocess.Popen(
            command, cwd=root, env=settings,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
        ) as process:
            results = read_results(process.stdout, names, echo=echo)
            return results, process.wait()
