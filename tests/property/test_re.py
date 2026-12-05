"""cam re --record（SessionStart の hook）の property test（P25、P26）。

プロセスの表は CAM_TEST_PROCS（pid|ppid|tty|lstart|args）、claude の pid は CAM_TEST_CLAUDE_PID で渡す。
どちらも #36 の cam re と同時に入ったので、直す前の版（dc82c8c^）にもある。
端末 ttys001 にシェル（pid 100）がいて、そこから claude を起動した形にし、記録は ~/.cam/re/ttys001 の行で見る。
"""

from __future__ import annotations

import json
import os
import threading
import time

import pytest
from hypothesis import example, given, note, settings
from hypothesis import strategies as st

from sandbox import Sandbox

T0 = "Wed Dec  2 01:00:00 2026"  # シェルの開始時刻
T1 = "Wed Dec  2 01:00:05 2026"  # claude の開始時刻
S1 = "11111111-1111-4111-8111-111111111111"
S2 = "22222222-2222-4222-8222-222222222222"


def setup(sb: Sandbox, procs: list[tuple]) -> dict[str, str]:
    (sb.home / ".claude" / "sessions").mkdir(parents=True)
    (sb.home / ".claude" / "projects" / "-w").mkdir(parents=True)
    (sb.root / "work").mkdir()
    sb.add_commands(["aa"])
    rows = [(100, 1, "ttys001", T0, "-zsh"), *procs]
    (sb.root / "procs").write_text("".join("|".join(map(str, p)) + "\n" for p in rows))
    return {"CAM_TEST_PROCS": str(sb.root / "procs")}


def session_json(pid: int, sid: str, entrypoint, kind: str = "interactive") -> str:
    d = {"pid": pid, "sessionId": sid, "cwd": "/w", "kind": kind, "procStart": T1}
    if entrypoint is not None:
        d["entrypoint"] = entrypoint
    return json.dumps(d)


def put_session(sb: Sandbox, pid: int, text: str) -> None:
    """sessions のファイルを、一時ファイルに書いてから rename で置く（読む側が書きかけを見ないように）"""
    d = sb.home / ".claude" / "sessions"
    tmp = d / f".{pid}.tmp"
    tmp.write_text(text)
    os.replace(tmp, d / f"{pid}.json")


def record(sb: Sandbox, env: dict, pid: int, sid: str):
    hook = json.dumps({"session_id": sid, "transcript_path": str(sb.home / ".claude/projects/-w" / f"{sid}.jsonl"),
                       "cwd": str(sb.root / "work"), "hook_event_name": "SessionStart", "source": "startup"})
    return sb.run("re", "--record", env={**env, "CAM_TEST_CLAUDE_PID": str(pid)}, input=hook + "\n")


def records(sb: Sandbox) -> list[dict]:
    f = sb.cam_home / "re" / "ttys001"
    return [json.loads(l) for l in f.read_text().splitlines() if l] if f.exists() else []


# ---- P25（dc82c8c）: 遅れて現れる sessions のファイルを待つ ----
# 1例ごとに最大 1.5 秒待つので、例の数を 10 に絞る（25 例だと1回の実行で30秒を超えうる）
@settings(max_examples=10)
@given(st.integers(0, 15).map(lambda n: n / 10), st.sampled_from(["claude", "claude --dangerously-skip-permissions"]))
@example(0.5, "claude --dangerously-skip-permissions")  # tests/re_test.sh 6-2 と同じ遅れ。直す前はすぐに諦めた
def test_record_waits_for_session_file(delay, args):
    with Sandbox() as sb:
        env = setup(sb, [(200, 100, "ttys001", T1, args)])
        text = session_json(200, S1, "cli")
        if delay == 0:
            put_session(sb, 200, text)  # /clear と /resume のとき。hook の前からある
            timer = None
        else:
            # タイマーは cam を起動する前に始める。遅れは hook の開始から数える
            timer = threading.Timer(delay, put_session, (sb, 200, text))
            timer.start()
        t = time.monotonic()
        try:
            p = record(sb, env, 200, S1)
        finally:
            if timer:
                timer.join()
        took = time.monotonic() - t
        got = records(sb)
        note(f"delay={delay} took={took:.2f}s rc={p.returncode} stdout={p.stdout!r} stderr={p.stderr!r} records={got}")
        assert [r["id"] for r in got] == [S1], \
            f"PROPERTY_FAILED: sessions のファイルが {delay} 秒後に現れたのに記録しなかった（記録 {len(got)} 件）"
        assert p.returncode == 0 and p.stdout == "", "PROPERTY_FAILED: hook が何か出したか 0 以外で終わった"


# ---- P26（dc82c8c）: entrypoint が cli でないセッションを記録しない ----
def trailing_newline_cli(e) -> bool:
    return isinstance(e, str) and e.endswith("\n") and e.rstrip("\n") == "cli"


# entrypoint は Claude Code が書く値（cli、sdk-cli など）に加えて、任意の文字と「無い」も試す。
# 「cli の後ろに改行だけが付いた値」は外し、下の test_record_rejects_trailing_newline_entrypoint で別に見る。
# 今の cam は jq の出力を $(...) で受け、末尾の改行が落ちて cli と同じに扱う（#53）。ここに残すとランダムに赤くなる
entrypoints = st.one_of(st.none(), st.sampled_from(["sdk-cli", "sdk-ts", "sdk-py", "mcp", "", "CLI", "cli "]),
                        st.text(max_size=12)).filter(lambda e: e != "cli" and not trailing_newline_cli(e))
launch_args = st.sampled_from(["claude -p say ok", "claude", "claude --resume"])


def check_not_recorded(entrypoint, args) -> None:
    with Sandbox() as sb:
        env = setup(sb, [(200, 100, "ttys001", T1, "claude"), (210, 100, "ttys001", T1, args)])
        # 先に端末の対話のセッション（entrypoint が cli）が記録されることを確かめる。ここで記録されなければ、
        # 下の「記録しない」は入口が動いていないだけになる
        put_session(sb, 200, session_json(200, S1, "cli"))
        record(sb, env, 200, S1)
        assert [r["id"] for r in records(sb)] == [S1], "PROPERTY_FAILED: entrypoint が cli のセッションを記録しなかった"
        put_session(sb, 210, session_json(210, S2, entrypoint))
        p = record(sb, env, 210, S2)
        got = records(sb)
        note(f"entrypoint={entrypoint!r} args={args!r} rc={p.returncode} stderr={p.stderr!r} records={got}")
        assert [r["id"] for r in got] == [S1], \
            f"PROPERTY_FAILED: entrypoint が {entrypoint!r} のセッションを記録し、端末の最後のセッションを上書きした"


@given(entrypoints, launch_args)
@example("sdk-cli", "claude -p say ok")  # claude -p は kind が interactive で entrypoint が sdk-cli
def test_record_only_cli_entrypoint(entrypoint, args):
    check_not_recorded(entrypoint, args)


# P26 の性質のうち、今の cam で成り立たない値（#53）。cli に改行を1〜3個付けた entrypoint も記録しない
@pytest.mark.xfail(strict=True, reason="$(...) が末尾の改行を落とす。#53")
@given(st.integers(1, 3).map(lambda n: "cli" + "\n" * n), launch_args)
@example("cli\n", "claude")
@example("cli\n\n", "claude -p say ok")
def test_record_rejects_trailing_newline_entrypoint(entrypoint, args):
    check_not_recorded(entrypoint, args)
