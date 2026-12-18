"""起動用コマンドで信頼済みにする property test（P14、P15）。

起動用コマンド（~/.cam/bin/<名前>）は、試験する cam に cam add で作らせる（中身を手で書かない）。
~/.cam/bin/cam は試験する cam へのリンクにする。claude は sandbox の偽物で、起動された瞬間の
全 .claude.json を $SB/snap に写す（「claude が起動する前に」を見るため）。
#101 段2 から、プロファイルの起動用コマンドは、起動するプロファイルの .claude.json を書いた時点で claude を起動し、
~/.claude.json とほかのプロファイルは cam が裏で書いてロックを手放す（docs/invariants.md の S1・S4・S7 の (a)・(b)）。
そこで起動するプロファイルは起動の瞬間の写しで、ほかは裏の同期が終わった後の中身で見る。--default のコマンド
（cam trust は全部を書いてから claude を起動する）は、今までどおり全部を起動の瞬間の写しで見る。
git リポジトリは .git のフォルダかファイルを置くだけにする（cam はその有無しか見ない）。
"""

from __future__ import annotations

import json
import os
import time
from pathlib import Path

from hypothesis import example, given, note
from hypothesis import strategies as st

from sandbox import Sandbox

PROFILES = ["camtest-a", "camtest-b"]
DEFAULT = "camtest-d"

# 偽の claude から source される。起動された瞬間の ~/.claude.json と全プロファイルの .claude.json を写す
CLAUDE_HOOK = r'''
/bin/mkdir -p "$SB/snap"
pwd -P >"$SB/snap/cwd"
i=0
for f in "$HOME/.claude.json" "$HOME/.cam/profiles"/*/.claude.json; do
    [[ -f "$f" ]] || continue
    i=$((i + 1))
    /bin/cp "$f" "$SB/snap/$i.json"
    echo "$i $f" >>"$SB/snap/index"
done
'''


def write_json(p: Path, v) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(v, ensure_ascii=False, indent=1) + "\n")


def setup_launchers(sb: Sandbox, profiles: list[str]) -> None:
    b = sb.cam_home / "bin"
    b.mkdir(parents=True)
    (b / "cam").symlink_to(sb.cam)
    (sb.home / ".claude").mkdir()
    for n in profiles:
        p = sb.run("add", n, "--no-login")
        note(f"cam add {n}: exit={p.returncode} {p.stdout} {p.stderr}")
        assert p.returncode == 0 and (b / n).is_file(), f"起動用コマンド {n} を作れなかった: {p.stderr}"
    p = sb.run("add", DEFAULT, "--default")
    assert p.returncode == 0 and (b / DEFAULT).is_file(), f"起動用コマンド {DEFAULT} を作れなかった: {p.stderr}"
    (sb.root / "claude-hook").write_text(CLAUDE_HOOK)


def alive(pid: str | None) -> bool:
    if not pid or not pid.isdigit():
        return False
    try:
        os.kill(int(pid), 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def wait_sync_bg(sb: Sandbox, timeout: float = 60) -> dict[str, str]:
    """裏の同期が終わるまで待ち、状態ファイル（~/.cam/sync-bg.state）の中身を返す（無ければ空）。
    終わったとみなすのは、生きている cam がロックを持っておらず、状態ファイルが「running で pid のプロセスが生きている」でないとき"""
    lock = sb.cam_home / ".sync.lock"
    state = sb.cam_home / "sync-bg.state"
    deadline = time.monotonic() + timeout
    while True:
        pidf = lock / "pid"
        held = lock.is_dir() and (not pidf.exists() or alive(pidf.read_text().strip()))
        st: dict[str, str] = {}
        if state.exists():
            for line in state.read_text().splitlines():
                k, _, v = line.partition("=")
                st[k] = v
        if not held and not (st.get("status") == "running" and alive(st.get("pid"))):
            return st
        assert time.monotonic() < deadline, f"裏の同期が {timeout:.0f}秒で終わらない（状態: {st}）"
        time.sleep(0.05)


def read_json_or_empty(f: Path) -> dict:
    try:
        v = json.loads(f.read_text())
    except (OSError, json.JSONDecodeError):
        v = {}
    return v if isinstance(v, dict) else {}


def launch(sb: Sandbox, name: str, cwd: Path) -> dict[str, dict]:
    """起動用コマンドを cwd で走らせ、.claude.json を {パス: 中身} で返す。
    起動するプロファイルの .claude.json（--default のコマンドでは全部）は claude が起動した瞬間の写し、
    ほかは裏の同期が成功で終わった後の中身"""
    p = sb.run("--resume", "x", program=sb.cam_home / "bin" / name, cwd=cwd)
    note(f"{name} in {cwd}: exit={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}")
    snap = sb.root / "snap"
    assert (snap / "cwd").exists(), f"claude が起動されなかった: {p.stderr}"
    st = wait_sync_bg(sb)
    note(f"裏の同期の状態: {st}")
    assert st.get("status", "ok") == "ok" and st.get("failures", "0") == "0", f"裏の同期が成功で終わっていない: {st}"
    self_pj = None if name == DEFAULT else str(sb.cam_home / "profiles" / name / ".claude.json")
    out = {}
    for line in (snap / "index").read_text().splitlines() if (snap / "index").exists() else []:
        i, f = line.split(" ", 1)
        if self_pj is None or f == self_pj:
            out[f] = read_json_or_empty(snap / f"{i}.json")
        else:
            out[f] = read_json_or_empty(Path(f))
    return out


def trusted(v: dict, key: str) -> bool:
    pr = v.get("projects")
    return isinstance(pr, dict) and isinstance(pr.get(key), dict) and pr[key].get("hasTrustDialogAccepted") is True


SEGS = ["Documents", "src", "work", "lib", "a", "b"]


# ---- P14（6582c42）: 起動用コマンドでリポジトリのいちばん上を信頼済みに ----
@st.composite
def repo_layout(draw):
    outer = draw(st.lists(st.sampled_from(SEGS), min_size=1, max_size=2))   # ホームからリポジトリの親まで
    repo = draw(st.sampled_from(["repo", "cam", "app"]))
    inner = draw(st.lists(st.sampled_from(SEGS), max_size=3))                # リポジトリの中の起動するフォルダ
    # リポジトリの中の、.git ファイルを置くフォルダ（worktree・サブモジュール）。0 は置かない
    nested = draw(st.integers(0, len(inner)))
    nprof = draw(st.integers(1, len(PROFILES)))
    who = draw(st.sampled_from(PROFILES[:nprof] + [DEFAULT]))
    # ファイルごとに、前から信頼済みのフォルダ（リポジトリの親たちと、無関係のフォルダから選ぶ。0..len(outer) は outer の深さ）
    nfiles = nprof + 1
    pre = draw(st.lists(st.sets(st.integers(-1, len(outer))), min_size=nfiles, max_size=nfiles))
    # 起動の範囲（起動したフォルダからいちばん近い .git まで）の中を、前から信頼済みにしておくファイル
    pre_in_range = draw(st.lists(st.one_of(st.none(), st.integers(0, len(inner))), min_size=nfiles, max_size=nfiles))
    return outer, repo, inner, nested, nprof, who, pre, pre_in_range


@given(repo_layout())
# issue #24 の実例: ~/Documents は全アカウントで信頼済みでも、その下の新しいリポジトリのサブフォルダで起動すると確認が出た
@example((["Documents"], "repo", ["src"], 0, 2, "camtest-a", [{1}, {1}, {1}], [None, None, None]))
def test_launcher_trusts_repo_root(layout):
    outer, repo, inner, nested, nprof, who, pre, pre_in_range = layout
    profiles = PROFILES[:nprof]
    with Sandbox() as sb:
        setup_launchers(sb, profiles)
        home = sb.home
        root = home.joinpath(*outer, repo)
        cwd = root.joinpath(*inner)
        cwd.mkdir(parents=True, exist_ok=True)
        (root / ".git").mkdir()
        if nested:
            (root.joinpath(*inner[:nested]) / ".git").write_text("gitdir: /elsewhere\n")
        # Claude Code が信頼を探す範囲: 起動したフォルダから上へ、いちばん近い .git のあるフォルダまで
        near = root.joinpath(*inner[:nested]) if nested else root
        rng = [cwd]
        while rng[-1] != near:
            rng.append(rng[-1].parent)
        files = [home / ".claude.json"] + [sb.cam_home / "profiles" / n / ".claude.json" for n in profiles]
        before = {}
        for i, f in enumerate(files):
            keys = set()
            for d in pre[i]:
                keys.add("/unrelated/dir" if d < 0 else str(home.joinpath(*outer[:d])) if d > 0 else str(home / "x"))
            if pre_in_range[i] is not None:
                keys.add(str(rng[min(pre_in_range[i], len(rng) - 1)]))
            v = {"projects": {k: {"hasTrustDialogAccepted": True} for k in sorted(keys)}}
            if f != home / ".claude.json":
                v["oauthAccount"] = {"emailAddress": f"{f.parent.name}@example.com"}
            write_json(f, v)
            before[str(f)] = v
        snap = launch(sb, who, cwd)

    note(f"範囲: {[str(r) for r in rng]}")
    pre_true = {k for v in before.values() for k in v["projects"]}
    for f, v0 in before.items():
        v = snap.get(f, {})
        assert any(trusted(v, str(r)) for r in rng), \
            f"{who} を {cwd} で起動したとき、{f} で範囲 {[str(r) for r in rng]} のどれも信頼済みでない"
        if not any(trusted(v0, str(r)) for r in rng):
            assert trusted(v, str(near)), f"{f} にリポジトリのいちばん上 {near} が信頼済みで書かれていない"
        added = set((v.get("projects") or {})) - set(v0["projects"])
        extra = added - {str(near)} - pre_true
        assert not extra, f"{f} に、リポジトリのいちばん上でもどこかで信頼済みでもないフォルダが書かれた: {sorted(extra)}"


# ---- P15（c6cd643）: ホームが git リポジトリでもホームを書かない ----
@given(
    inner=st.lists(st.sampled_from(SEGS), max_size=3),
    nested=st.integers(0, 3),
    nprof=st.integers(0, len(PROFILES)),
    data=st.data(),
)
# issue #24 の形: ホームに .git があり、~/Documents/x（その下に .git は無い）で起動するとホームを信頼済みに書いた
@example(inner=["Documents", "x"], nested=0, nprof=1, data=None)
def test_home_repo_never_trusted(inner, nested, nprof, data):
    nested = min(nested, len(inner))
    profiles = PROFILES[:nprof]
    cands = profiles + [DEFAULT]
    who = data.draw(st.sampled_from(cands), label="who") if data is not None else DEFAULT
    with Sandbox() as sb:
        setup_launchers(sb, profiles)
        home = sb.home
        (home / ".git").mkdir()
        cwd = home.joinpath(*inner)
        cwd.mkdir(parents=True, exist_ok=True)
        if nested:
            (home.joinpath(*inner[:nested]) / ".git").mkdir(exist_ok=True)
        files = [home / ".claude.json"] + [sb.cam_home / "profiles" / n / ".claude.json" for n in profiles]
        for f in files:
            write_json(f, {"projects": {}})
        snap = launch(sb, who, cwd)

    assert snap, "claude が起動した時点で .claude.json が1つも無い"
    for f, v in snap.items():
        assert str(home) not in (v.get("projects") or {}), \
            f"{who} を {cwd} で起動したとき、{f} にホームフォルダ {home} が書かれた"


# ---- issue #70: ホームが git リポジトリでも、起動したフォルダから .git までの範囲を信頼済みにする ----
# 一番上（いちばん近い .git）がホームになるときは、ホームではなく起動したフォルダを書く。
# Claude Code 2.1.340 は起動したフォルダから上へたどるので、起動したフォルダが信頼済みなら確認画面を出さない
@given(
    inner=st.lists(st.sampled_from(SEGS), min_size=1, max_size=3),
    nested=st.integers(0, 3),
    nprof=st.integers(0, len(PROFILES)),
    data=st.data(),
)
@example(inner=["proj"], nested=0, nprof=1, data=None)
def test_home_repo_trusts_range(inner, nested, nprof, data):
    nested = min(nested, len(inner))
    profiles = PROFILES[:nprof]
    cands = profiles + [DEFAULT]
    who = data.draw(st.sampled_from(cands), label="who") if data is not None else DEFAULT
    with Sandbox() as sb:
        setup_launchers(sb, profiles)
        home = sb.home
        (home / ".git").mkdir()
        cwd = home.joinpath(*inner)
        cwd.mkdir(parents=True, exist_ok=True)
        if nested:
            (home.joinpath(*inner[:nested]) / ".git").mkdir(exist_ok=True)
        near = home.joinpath(*inner[:nested]) if nested else home
        rng = [cwd]
        while rng[-1] != near:
            rng.append(rng[-1].parent)
        files = [home / ".claude.json"] + [sb.cam_home / "profiles" / n / ".claude.json" for n in profiles]
        for f in files:
            write_json(f, {"projects": {}})
        snap = launch(sb, who, cwd)

    want = cwd if near == home else near
    assert snap, "claude が起動した時点で .claude.json が1つも無い"
    for f, v in snap.items():
        assert any(trusted(v, str(r)) for r in rng), \
            f"{who} を {cwd} で起動したとき、{f} で範囲 {[str(r) for r in rng]} のどれも信頼済みでない"
        assert trusted(v, str(want)), f"{f} に {want} が信頼済みで書かれていない"
