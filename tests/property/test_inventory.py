"""bugs.toml（直した不具合の一覧）の検算。

- 00d59a1（#48 を始めた時点の main）までの、マージでないコミットが全部、不具合の修正（bug）か
  それ以外（other）のどちらかに分けてあること。分け忘れたコミットがあれば落ちる。
- 各行の試験が実際にあること（pytest の関数か、CamBar の試験の名前）。
試験が無い行は test = "none" と、無い理由（no_test_reason）を書く。
"""

from __future__ import annotations

import re
import subprocess
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BASE = "00d59a1"
DATA = tomllib.loads((HERE / "bugs.toml").read_text())


def _git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True, check=True).stdout


def test_every_commit_is_classified():
    commits = _git("log", "--no-merges", "--format=%h", "--abbrev=7", BASE).split()
    classified = {b["fix"] for b in DATA["bug"]} | {c for o in DATA["other"] for c in o["commits"]}
    missing = [c for c in commits if c not in classified]
    assert not missing, f"bugs.toml で分けていないコミット: {missing}"
    unknown = [c for c in classified if c not in commits]
    assert not unknown, f"{BASE} までに無いコミット: {unknown}"


def test_every_bug_has_a_test_or_a_reason():
    swift_sources = "\n".join(p.read_text() for p in (HERE / "cambar").rglob("*.swift")) \
        if (HERE / "cambar").exists() else ""
    for b in DATA["bug"]:
        t = b["test"]
        if t == "none":
            assert b.get("no_test_reason"), f"{b['id']}: 試験が無いのに理由が無い"
            continue
        if b.get("lang") == "swift":
            name = t.split("/")[-1]
            assert re.search(rf"\bfunc {re.escape(name)}\b", swift_sources), f"{b['id']}: Swift の試験 {name} が無い"
            continue
        path, func = t.split("::")
        src = (ROOT / path).read_text() if (ROOT / path).exists() else ""
        assert re.search(rf"^def {re.escape(func)}\(", src, re.M), f"{b['id']}: {t} が無い"
