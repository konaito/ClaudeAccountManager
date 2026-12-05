"""cam sync の property test（P03、P07、P08、P16、P29、P30）。

cam は CLI（cam sync <名前>）だけで呼び、結果は一時 HOME のファイルで見る。
直す前の版でも同じ試験コードが走るよう、入口は cam sync だけにし、準備はファイルを直接置いて行う。
例ごとに Sandbox を作り直す。
"""

from __future__ import annotations

import fnmatch
import json
import os
from pathlib import Path

from hypothesis import assume, example, given, note
from hypothesis import strategies as st

from sandbox import Sandbox

PROFILES = ["aa", "bb", "cc"]


# ---- 道具 ----
def read_json(p: Path) -> dict:
    """無い・読めないファイルは {} にする（古い版でファイルが作られないときも assert で落とすため）"""
    try:
        v = json.loads(p.read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return {}
    return v if isinstance(v, dict) else {}


def write_json(p: Path, v) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(v, ensure_ascii=False, indent=1) + "\n")


def prepare(sb: Sandbox, names: list[str]) -> None:
    (sb.home / ".claude").mkdir(parents=True, exist_ok=True)
    for n in names:
        (sb.cam_home / "profiles" / n).mkdir(parents=True, exist_ok=True)


def profile_json(sb: Sandbox, name: str) -> Path:
    return sb.cam_home / "profiles" / name / ".claude.json"


def master_json(sb: Sandbox) -> Path:
    return sb.home / ".claude.json"


def sync(sb: Sandbox, name: str):
    p = sb.run("sync", name)
    note(f"cam sync {name}: exit={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}")
    return p


# ---- P03（030a4a0）: 信頼済みフォルダの同期 ----
TRUST_PATHS = ["/Users/u/Documents", "/Users/u/Documents/repo", "/work/r1", "/work/r2", "/tmp/x y"]
projects_st = st.dictionaries(st.sampled_from(TRUST_PATHS),
                              st.fixed_dictionaries({"hasTrustDialogAccepted": st.booleans()}), max_size=4)


@given(
    master=st.one_of(st.none(), projects_st),
    profiles=st.lists(projects_st, min_size=1, max_size=len(PROFILES)),
    data=st.data(),
)
# PR #8 の形: 大元で信頼したフォルダが、ほかのアカウント（aa）の .claude.json に無いので確認が出た
@example(master={"/Users/u/Documents/repo": {"hasTrustDialogAccepted": True}},
         profiles=[{}], data=None)
def test_trusted_dirs_reach_profile(master, profiles, data):
    names = PROFILES[:len(profiles)]
    target = data.draw(st.sampled_from(names), label="target") if data is not None else names[0]
    with Sandbox() as sb:
        prepare(sb, names)
        if master is not None:
            write_json(master_json(sb), {"projects": master})
        for n, pr in zip(names, profiles):
            write_json(profile_json(sb, n), {"oauthAccount": {"emailAddress": f"{n}@example.com"}, "projects": pr})
        before = read_json(profile_json(sb, target))
        p = sync(sb, target)
        assert p.returncode == 0, f"cam sync が止まった: {p.stderr}"
        after = read_json(profile_json(sb, target))

    every = ([master] if master is not None else []) + profiles
    trusted = {k for pr in every for k, v in pr.items() if v.get("hasTrustDialogAccepted") is True}
    got = after.get("projects", {})
    for k in sorted(trusted):
        assert got.get(k, {}).get("hasTrustDialogAccepted") is True, \
            f"どれかの .claude.json で信頼済みの {k} が、{target} の .claude.json で信頼済みになっていない"
    for k in TRUST_PATHS:
        if k in trusted:
            continue
        was = before.get("projects", {}).get(k, {}).get("hasTrustDialogAccepted")
        now = got.get(k, {}).get("hasTrustDialogAccepted")
        assert now == was, f"どこでも信頼済みでない {k} の値が {was} から {now} に変わった（false が写った）"
    assert after.get("oauthAccount") == before.get("oauthAccount"), \
        f"{target} の oauthAccount が変わった: {before.get('oauthAccount')} → {after.get('oauthAccount')}"


# ---- P07（097bdde）: lock をアカウントごとに ----
LOCK_NAMES = [".oauth_refresh.lock", ".oauth_refresh.lock.owner", "mcp-refresh-abc.lock", "computer-use.lock",
              "server.lock"]
LOCK_PATTERNS = ["*.lock", "*.lock.*"]
LOOP_DIRS = ["sessions", "projects", "plugins", "todos"]


def is_lock(name: str) -> bool:
    return any(fnmatch.fnmatchcase(name, pat) for pat in LOCK_PATTERNS)


@given(
    in_master=st.sets(st.sampled_from(LOCK_NAMES)),
    old_links=st.sets(st.sampled_from(LOCK_NAMES)),
    outside_links=st.sets(st.sampled_from(LOCK_NAMES)),
    loops=st.sets(st.sampled_from(LOOP_DIRS)),
)
# PR #12 の実例: ~/.claude に .oauth_refresh.lock（mkdir の lock）があり、前の版が張ったリンクがプロファイルに残り、
# 並行した sync の残骸 ~/.claude/sessions/sessions -> ~/.claude/sessions がある
@example(in_master={".oauth_refresh.lock"}, old_links={".oauth_refresh.lock"}, outside_links=set(),
         loops={"sessions"})
def test_lock_files_are_per_account(in_master, old_links, outside_links, loops):
    outside_links = outside_links - old_links
    with Sandbox() as sb:
        prepare(sb, ["aa"])
        master = sb.home / ".claude"
        prof = sb.cam_home / "profiles" / "aa"
        (master / "settings.json").write_text("{}\n")
        for n in in_master:
            if n == ".oauth_refresh.lock":
                (master / n).mkdir()
            else:
                (master / n).write_text("1\n")
        for n in old_links:
            os.symlink(str(master / n), prof / n)
        outside = sb.root / "outside"
        outside.mkdir()
        for n in outside_links:
            (outside / n).write_text("x\n")
            os.symlink(str(outside / n), prof / n)
        for d in loops:
            (master / d).mkdir(exist_ok=True)
            os.symlink(str(master / d), master / d / d)
        note(f"profile before: {sorted(os.listdir(prof))}")
        p = sync(sb, "aa")
        assert p.returncode == 0, f"cam sync が止まった: {p.stderr}"

        bad = []
        for e in os.listdir(prof):
            q = prof / e
            if is_lock(e) and q.is_symlink() and os.readlink(q).startswith(str(master) + "/"):
                bad.append(f"{e} -> {os.readlink(q)}")
        assert not bad, f"アカウントごとに分ける lock が ~/.claude へのリンクになっている: {bad}"
        for n in outside_links:
            q = prof / n
            assert q.is_symlink() and os.readlink(q) == str(outside / n), \
                f"~/.claude の外を指すリンク {n} が消えたか変わった"
        loops_left = [d for d in os.listdir(master)
                      if (master / d / d).is_symlink() and os.readlink(master / d / d) == str(master / d)]
        assert not loops_left, f"~/.claude/X/X が自分を指すリンクが残っている: {loops_left}"


# ---- P08（94f4205）: 実体のフォルダの中にリンクを作らない ----
# 偽の ln。プロファイルの中に張るリンクの宛先の名前が $SB/ln-race にあり、まだ何も無ければ、
# 張る直前に Claude Code が作ったのと同じく実体のフォルダを作る。そのあと本物の /bin/ln に渡す。
FAKE_LN = r'''#!/bin/bash
# cam-property-fake
dst="${!#}"
case "$dst" in
    "$HOME/.cam/profiles/"*)
        if [[ -f "$SB/ln-race" ]] && /usr/bin/grep -qxF -- "${dst##*/}" "$SB/ln-race" && [[ ! -e "$dst" && ! -L "$dst" ]]; then
            /bin/mkdir "$dst"
            echo "$dst" >>"$SB/ln.log"
        fi ;;
esac
exec /bin/ln "$@"
'''
RACE_DIRS = ["projects", "plugins", "statsig", "sessions", "todos", "shell-snapshots"]


@given(
    shared=st.sets(st.sampled_from(RACE_DIRS), min_size=1),
    data=st.data(),
)
# PR #13 の形: ln -sn の直前に Claude Code が projects を作り、その中に projects -> ~/.claude/projects ができた
@example(shared={"projects"}, data=None)
def test_no_link_inside_real_dir(shared, data):
    race = data.draw(st.sets(st.sampled_from(sorted(shared)), min_size=1), label="race") if data is not None else shared
    with Sandbox() as sb:
        prepare(sb, ["aa"])
        sb.write_fake("ln", FAKE_LN)
        master = sb.home / ".claude"
        prof = sb.cam_home / "profiles" / "aa"
        for d in shared:
            (master / d).mkdir(exist_ok=True)
            (master / d / "keep").write_text("1\n")
        (sb.root / "ln-race").write_text("\n".join(sorted(race)) + "\n")
        p = sync(sb, "aa")
        raced = sb.log_lines("ln")
        note(f"偽の ln が先に作ったフォルダ: {raced}")
        assert raced, "偽の ln が一度も宛先のフォルダを作らなかった（試験の前提が崩れている）"
        bad = []
        for e in os.listdir(prof):
            d = prof / e
            if d.is_symlink() or not d.is_dir():
                continue
            for c in os.listdir(d):
                q = d / c
                if q.is_symlink() and os.readlink(q).startswith(str(master) + "/"):
                    bad.append(f"{e}/{c} -> {os.readlink(q)}")
        assert not bad, f"実体のフォルダの中に ~/.claude を指すリンクができた: {bad}"


# ---- P16（9296683）: 取り込みで ~/.claude.json を書けないとき止まる ----
# 偽の mktemp。~/.claude.json の一時ファイル（$HOME/.claude.json.cam.XXXXXX）だけ作れない。ほかは本物に渡す
FAKE_MKTEMP = r'''#!/bin/bash
# cam-property-fake
if [[ "${!#}" == "$HOME/.claude.json.cam.XXXXXX" ]]; then
    echo "${!#}" >>"$SB/mktemp.log"
    echo "mktemp: 偽: ${!#} を作れない" >&2
    exit 1
fi
exec /usr/bin/mktemp "$@"
'''
MCP_NAMES = ["m1", "m2", "m3", "m4"]
mcp_val = st.fixed_dictionaries({"type": st.just("stdio"), "command": st.sampled_from(["npx", "uvx", "node"]),
                                 "args": st.lists(st.sampled_from(["-y", "a", "b"]), max_size=2)})
mcp_dict = st.dictionaries(st.sampled_from(MCP_NAMES), mcp_val, max_size=3)


@given(master=mcp_dict, profiles=st.lists(mcp_dict, min_size=1, max_size=len(PROFILES)), data=st.data())
# issue #26 の形: aa で足した m2 を取り込むときに、~/.claude.json の一時ファイルが作れない
@example(master={"m1": {"type": "stdio", "command": "npx", "args": []}},
         profiles=[{"m2": {"type": "stdio", "command": "uvx", "args": ["a"]}}], data=None)
def test_master_write_failure_stops(master, profiles, data):
    adds = {k for pr in profiles for k in pr} - set(master)
    assume(adds)
    names = PROFILES[:len(profiles)]
    target = data.draw(st.sampled_from(names), label="target") if data is not None else names[0]
    with Sandbox() as sb:
        prepare(sb, names)
        sb.write_fake("mktemp", FAKE_MKTEMP)
        write_json(master_json(sb), {"mcpServers": master})
        for n, pr in zip(names, profiles):
            write_json(profile_json(sb, n), {"mcpServers": pr})
        orig = master_json(sb).read_bytes()
        p = sync(sb, target)
        tried = sb.log_lines("mktemp")
        assert tried, "取り込みで ~/.claude.json の一時ファイルを作ろうとしなかった（試験の前提が崩れている）"
        assert p.returncode != 0, f"~/.claude.json を書けなかったのに cam sync が 0 で終わった（取り込む MCP: {sorted(adds)}）"
        assert master_json(sb).read_bytes() == orig, "~/.claude.json が変わった"


# ---- P29（cbeddcb）: githubRepoPaths の並べ替え・削除が写る ----
REPO_PATHS = {
    "konaito/cam": ["/Users/u/Documents/cam", "/Users/u/Documents/cam.wt/a", "/Users/u/Documents/cam.wt/b",
                    "/Users/u/old/cam"],
    "konaito/lifeos": ["/Users/u/Documents/lifeos", "/Users/u/Documents/lifeos.wt/x"],
}
gh_st = st.fixed_dictionaries({}, optional={r: st.lists(st.sampled_from(ps), unique=True, min_size=1, max_size=len(ps))
                                            for r, ps in REPO_PATHS.items()}).filter(bool)


@st.composite
def gh_change(draw):
    gh = draw(gh_st)
    repo = draw(st.sampled_from(sorted(gh)))
    old = gh[repo]
    if draw(st.booleans()):
        perm = draw(st.permutations(old))
        new = perm[:draw(st.integers(0, len(old)))]
    else:
        new = None  # リポジトリのキーごと消す
    return gh, repo, new


@given(gh_change(), st.integers(1, len(PROFILES)), st.data())
# issue #45 の形: Claude Code が bb で起動したパスを先頭へ移し、無くなったパスを消した
@example(({"konaito/cam": ["/Users/u/Documents/cam", "/Users/u/old/cam", "/Users/u/Documents/cam.wt/a"]},
          "konaito/cam", ["/Users/u/Documents/cam.wt/a", "/Users/u/Documents/cam"]), 2, None)
def test_github_repo_paths_follow_change(change, n, data):
    gh, repo, new = change
    assume(new != gh[repo])
    names = PROFILES[:n]
    if data is not None:
        changed = data.draw(st.sampled_from(names), label="changed")
        first = data.draw(st.sampled_from(names), label="first sync")
        second = data.draw(st.sampled_from(names), label="second sync")
    else:
        changed, first, second = names[-1], names[0], names[0]
    with Sandbox() as sb:
        prepare(sb, names)
        write_json(master_json(sb), {"githubRepoPaths": gh})
        for nm in names:
            write_json(profile_json(sb, nm), {"oauthAccount": {"emailAddress": f"{nm}@example.com"},
                                              "githubRepoPaths": gh})
        p = sync(sb, first)
        assert p.returncode == 0, f"1回目の cam sync が止まった: {p.stderr}"
        cj = read_json(profile_json(sb, changed))
        g = dict(cj.get("githubRepoPaths") or {})
        if new is None:
            g.pop(repo, None)
        else:
            g[repo] = new
        cj["githubRepoPaths"] = g
        write_json(profile_json(sb, changed), cj)
        p = sync(sb, second)
        assert p.returncode == 0, f"2回目の cam sync が止まった: {p.stderr}"
        files = {"~/.claude.json": read_json(master_json(sb))}
        files.update({nm: read_json(profile_json(sb, nm)) for nm in names})

    for label, v in files.items():
        got = (v.get("githubRepoPaths") or {}).get(repo)
        assert got == new, f"{changed} で {repo} を {gh[repo]} → {new} にしたのに、{label} は {got}"
        for r, ps in gh.items():
            if r != repo:
                other = (v.get("githubRepoPaths") or {}).get(r)
                assert other == ps, f"変えていない {r} が {label} で {ps} → {other} になった"


# ---- P30（5c5c885）: プロファイルで足した MCP が広がる ----
@given(master=mcp_dict, profiles=st.lists(mcp_dict, min_size=1, max_size=len(PROFILES)), data=st.data())
# PR #16 の形: aa の中で claude mcp add した m2 が、aa を起動した次の sync で消えた
@example(master={"m1": {"type": "stdio", "command": "npx", "args": []}},
         profiles=[{"m1": {"type": "stdio", "command": "npx", "args": []},
                    "m2": {"type": "stdio", "command": "uvx", "args": ["a"]}},
                   {"m1": {"type": "stdio", "command": "npx", "args": []}}], data=None)
def test_profile_mcp_spreads(master, profiles, data):
    names = PROFILES[:len(profiles)]
    target = data.draw(st.sampled_from(names), label="target") if data is not None else names[0]
    with Sandbox() as sb:
        prepare(sb, names)
        write_json(master_json(sb), {"mcpServers": master})
        for nm, pr in zip(names, profiles):
            write_json(profile_json(sb, nm), {"oauthAccount": {"emailAddress": f"{nm}@example.com"}, "mcpServers": pr})
        p = sync(sb, target)
        assert p.returncode == 0, f"cam sync が止まった: {p.stderr}"
        m_after = read_json(master_json(sb)).get("mcpServers") or {}
        prof_after = {nm: read_json(profile_json(sb, nm)).get("mcpServers") for nm in names}

    adds = {k for pr in profiles for k in pr} - set(master)
    missing = sorted(adds - set(m_after))
    assert not missing, f"プロファイルにだけある MCP {missing} が ~/.claude.json に入っていない"
    for k in adds:
        assert m_after[k] in [pr[k] for pr in profiles if k in pr], f"取り込んだ {k} の中身がどのプロファイルとも違う"
    for k, v in master.items():
        assert m_after.get(k) == v, f"~/.claude.json にあった {k} の中身が変わった（大元が勝つはず）"
    assert set(m_after) == set(master) | adds, f"~/.claude.json の MCP が {sorted(m_after)}（期待 {sorted(set(master) | adds)}）"
    for nm, got in prof_after.items():
        assert got == m_after, f"{nm} の MCP {sorted(got or {})} が ~/.claude.json の {sorted(m_after)} と違う"
