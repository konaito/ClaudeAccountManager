"""bugs.toml の各行の試験を、直す前（fix の親）と今の版で走らせ、結果とログを残す（issue #48）。

使い方（リポジトリのいちばん上から）:
  uv run --project tests/property python tests/property/before_after.py [ID ...] [--out DIR] [--after-rev REV]

- 直す前の版は git archive <fix>^ で一時ディレクトリに取り出す。checkout はしない（本体も worktree も動かさない）。
- 今の版は、このリポジトリの作業ツリー（--after-rev を渡せばその版を取り出したもの）。
- 試験には CAM_UNDER_TEST（取り出した cam）と CAM_TREE_UNDER_TEST（取り出したツリー）を渡す。
- ログは <out>/<ID>/before.log と after.log、まとめは <out>/summary.json と summary.md に書く。
  既定の out は、本体の checkout の artifacts/issue-48（worktree を消してもログが残るように）。

判定:
  before が「落ちた」と数えるのは、pytest が試験の失敗（assert か hypothesis の反例）で終わったときだけ。
  ログに Falsifying example か AssertionError があり、SandboxAbort が無いこと。
  入口が無くて落ちたもの（ビルドできない、サブコマンドが無い）は entrance_missing と分けて数える。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DEFAULT_OUT = Path.home() / "Documents/cam/artifacts/issue-48"


def sh(*cmd: str, **kw) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def extract(rev: str, dest: Path) -> str:
    dest.mkdir(parents=True)
    full = sh("git", "-C", str(ROOT), "rev-parse", "--short", rev).stdout.strip()
    if not full:
        raise SystemExit(f"版が無い: {rev}")
    archive = subprocess.run(["git", "-C", str(ROOT), "archive", rev], capture_output=True, check=True).stdout
    subprocess.run(["tar", "-x", "-C", str(dest)], input=archive, check=True)
    return full


def classify(rc: int, log: str) -> str:
    # 試験のソースもログに出る（pytest は落ちた関数を引用する）ので、ログ全体を語で探さない。
    # 見るのは、pytest の「E 」で始まる行と、hypothesis と run.sh が行の頭に出す印だけ
    sig = [l for l in log.splitlines()
           if l.startswith(("E ", "Falsifying example", "Failing explicit example",
                            "PROPERTY_FAILED", "ENTRANCE_MISSING", "BUILD_FAILED", "NO_TESTS", "TEST_ERROR"))]
    text = "\n".join(sig)
    if "SandboxAbort" in text:
        return "aborted"
    if rc == 0:
        return "passed"
    if any(l.startswith("ENTRANCE_MISSING") for l in sig):
        return "entrance_missing"
    if rc == 1 and ("Falsifying example" in text or "Failing explicit example" in text
                    or "AssertionError" in text or "PROPERTY_FAILED" in text):
        return "failed"
    return "error"


def run_one(bug: dict, tree: Path, label: str, outdir: Path) -> dict:
    test = bug["test"]
    env = dict(os.environ)
    env["CAM_UNDER_TEST"] = str(tree / "cam")
    env["CAM_TREE_UNDER_TEST"] = str(tree)
    lang = bug.get("lang", "py")
    if lang == "swift":
        cmd = [str(HERE / "cambar" / "run.sh"), "--tree", str(tree), "--filter", test.split("/")[-1]]
    else:
        # --runxfail: 今の main に残る穴として xfail(strict) にした試験（P17、#52）も、印を外して走らせ、
        # 直す前も今も実際に落ちるかを記録する
        cmd = ["uv", "run", "--project", str(HERE), "pytest", "-x", "-q", "-p", "no:cacheprovider", "--runxfail",
               str(ROOT / test.split("::")[0]) + "::" + test.split("::")[1]]
    t0 = time.time()
    p = subprocess.run(cmd, cwd=str(ROOT), env=env, capture_output=True, text=True, timeout=3600)
    dt = time.time() - t0
    log = f"$ {' '.join(cmd)}\n# CAM_UNDER_TEST={env['CAM_UNDER_TEST']}\n# exit={p.returncode} time={dt:.1f}s\n\n{p.stdout}\n--- stderr ---\n{p.stderr}"
    (outdir / f"{label}.log").write_text(log)
    return {"exit": p.returncode, "result": classify(p.returncode, p.stdout + p.stderr), "seconds": round(dt, 1)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("ids", nargs="*")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--after-rev", default=None, help="今の版の代わりに試す版（既定は作業ツリー）")
    ap.add_argument("--only", choices=["before", "after", "both"], default="both")
    a = ap.parse_args()

    bugs = tomllib.loads((HERE / "bugs.toml").read_text())["bug"]
    if a.ids:
        bugs = [b for b in bugs if b["id"] in a.ids]
    a.out.mkdir(parents=True, exist_ok=True)
    # 行ごとの結果は <out>/<ID>/result.json に書く（別々のプロセスが別の行を同時に走らせても書き合わない）。
    # summary.json と summary.md は、最後に全部の result.json から作り直す
    summary = {}

    with tempfile.TemporaryDirectory(prefix="cam48.") as td:
        td = Path(td)
        after_tree = ROOT
        after_rev = sh("git", "-C", str(ROOT), "rev-parse", "--short", "HEAD").stdout.strip() + "（作業ツリー）"
        if a.after_rev:
            after_tree = td / "after"
            after_rev = extract(a.after_rev, after_tree)
        trees: dict[str, Path] = {}
        for b in bugs:
            outdir = a.out / b["id"]
            outdir.mkdir(exist_ok=True)
            if b["test"] == "none":
                (outdir / "result.json").write_text(json.dumps(
                    {"fix": b["fix"], "test": "none", "reason": b.get("no_test_reason", "")}, ensure_ascii=False))
                continue
            rp = outdir / "result.json"
            row = json.loads(rp.read_text()) if rp.exists() else {}
            row.update({"fix": b["fix"], "test": b["test"]})
            if a.only in ("before", "both"):
                parent = f"{b['fix']}^"
                if parent not in trees:
                    trees[parent] = td / f"before-{b['fix']}"
                    rev = extract(parent, trees[parent])
                else:
                    rev = sh("git", "-C", str(ROOT), "rev-parse", "--short", parent).stdout.strip()
                r = run_one(b, trees[parent], "before", outdir)
                row["before"] = {"rev": rev, **r}
            if a.only in ("after", "both"):
                r = run_one(b, after_tree, "after", outdir)
                row["after"] = {"rev": after_rev, **r}
            rp.write_text(json.dumps(row, ensure_ascii=False, indent=1))
            print(f"{b['id']} {b['fix']} before={row.get('before', {}).get('result')} after={row.get('after', {}).get('result')}",
                  flush=True)

    for rp in sorted(a.out.glob("P*/result.json")):
        summary[rp.parent.name] = json.loads(rp.read_text())
    (a.out / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=1))

    lines = ["| ID | 直したコミット | 試験 | 直す前 | 今 |", "|---|---|---|---|---|"]
    for k in sorted(summary):
        r = summary[k]
        if r.get("test") == "none":
            lines.append(f"| {k} | {r['fix']} | 無し（{r.get('reason', '')}） | - | - |")
            continue
        bf, af = r.get("before", {}), r.get("after", {})
        lines.append(f"| {k} | {r['fix']} | `{r['test']}` | {bf.get('result')}（{bf.get('rev')}） | {af.get('result')}（{af.get('rev')}） |")
    (a.out / "summary.md").write_text("\n".join(lines) + "\n")
    print((a.out / "summary.md").read_text())


if __name__ == "__main__":
    main()
