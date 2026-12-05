"""cam refresh <名前> の property test（P22、P24）。

Keychain は CAM_TEST_KEYCHAIN（<ディレクトリ>/<名前> のファイル）、動いている claude の一覧は CAM_TEST_PS で差し替える。
どちらも #23 の cam refresh と同時に入ったので、直す前の版（ca8a0f9^、b8e4010^）にもある。
claude は sandbox の偽物（呼ばれたら $SB/claude.log に「CLAUDE_CONFIG_DIR の最後の名前 引数」を残す）。
更新を試したかどうかは、偽の claude の記録で見る。
"""

from __future__ import annotations

import json
import time

from hypothesis import example, given, note
from hypothesis import strategies as st

from sandbox import FAKE_CLAUDE, Sandbox

NAMES = ["aa", "bb", "cc"]


def put_key(sb: Sandbox, name: str, exp: int, rexp: int) -> None:
    kc = sb.root / "kc"
    kc.mkdir(exist_ok=True)
    (kc / name).write_text(json.dumps({"claudeAiOauth": {
        "accessToken": f"tok-{name}", "refreshToken": "r", "expiresAt": exp * 1000, "refreshTokenExpiresAt": rexp * 1000}}))


def base_env(sb: Sandbox, ps_lines: list[str] | None = None) -> dict[str, str]:
    (sb.root / "ps").write_text("".join(l + "\n" for l in ps_lines or []))
    return {"CAM_TEST_KEYCHAIN": str(sb.root / "kc"), "CAM_TEST_PS": str(sb.root / "ps")}


def logged_name(sb: Sandbox, name: str, default: str | None) -> str:
    """偽の claude の記録での名前。--default のコマンドは CLAUDE_CONFIG_DIR を付けずに走るので「-」"""
    return "-" if name == default else name


def calls_for(sb: Sandbox, who: str) -> int:
    return sum(1 for l in sb.log_lines("claude") if l.split(" ", 1)[0] == who)


# ---- P22（ca8a0f9）: claude が PATH に無いとき、試した時刻を残さない ----
# 期限は「切れている」から「期限の5分前の窓の中」まで。窓の端（300秒）からは20秒離す（cam の今と試験の今のずれ）
@given(st.sampled_from(NAMES), st.one_of(st.none(), st.sampled_from(NAMES)),
       st.integers(-7 * 86400, 280), st.integers(1, 3))
@example("bb", None, -60, 1)  # issue #32: メニューバーの短い PATH で claude が見つからず、次の10分は試せなかった
def test_missing_claude_does_not_block_retry(target, default, exp_offset, missing_runs):
    with Sandbox() as sb:
        sb.add_commands(NAMES, default=default)
        now = int(time.time())
        put_key(sb, target, now + exp_offset, now + 86400)
        env = base_env(sb)
        sb.remove_fake("claude")
        first = []
        for _ in range(missing_runs):
            p = sb.run("refresh", target, env=env, allow_missing=("claude",))
            first.append((p.returncode, p.stdout, p.stderr))
        sb.write_fake("claude", FAKE_CLAUDE)
        p = sb.run("refresh", target, env=env)
        who = logged_name(sb, target, default)
        note(f"claude なしの回={first}\n戻した後: rc={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}\n"
             f"claude.log={sb.log_lines('claude')}")
        assert calls_for(sb, who) == 1, \
            f"PROPERTY_FAILED: claude を PATH に戻した直後の cam refresh {target} が更新を試さなかった（{p.stdout.strip()}）"


# ---- P24（b8e4010）: 期限を過ぎていれば、claude が動いていても更新する ----
def ps_line(pid: int, dir_: str | None, args: str) -> str:
    env = "PATH=/bin TERM=xterm" + (f" CLAUDE_CONFIG_DIR={dir_}" if dir_ else "")
    return f"{pid} claude{(' ' + args) if args else ''} {env}"


claude_args = st.sampled_from(["", "--resume", "--dangerously-skip-permissions", "-c", "--model opus"])
# 期限切れは5秒以上前、期限の前は期限から30秒以上後で、5分の窓の端（300秒）からも30秒以上離す
expired = st.integers(-7 * 86400, -5)
before_expiry = st.integers(30, 270)


@given(st.sampled_from(NAMES), st.one_of(st.none(), st.sampled_from(NAMES)),
       st.one_of(expired.map(lambda o: ("expired", o)), before_expiry.map(lambda o: ("window", o))),
       st.lists(claude_args, max_size=4), st.lists(st.sampled_from(NAMES), max_size=3))
@example("bb", None, ("expired", -60), ["", "--resume"], ["aa"])  # issue #37: bb の claude が2つ開いたまま期限切れ
def test_expired_refreshes_even_if_running(target, default, expiry, running, others):
    kind, offset = expiry
    with Sandbox() as sb:
        sb.add_commands(NAMES, default=default)
        now = int(time.time())
        put_key(sb, target, now + offset, now + 86400)
        tdir = None if target == default else str(sb.cam_home / "profiles" / target)
        lines = [ps_line(1000 + i, tdir, a) for i, a in enumerate(running)]
        # ほかのコマンドの claude も混ぜる。--default のコマンドを数える条件（CLAUDE_CONFIG_DIR=/… が無い）に
        # 当たらないよう、ほかのコマンドの行は必ずプロファイルのディレクトリを持たせる
        lines += [ps_line(2000 + i, str(sb.cam_home / "profiles" / o), "")
                  for i, o in enumerate(others) if o != target]
        p = sb.run("refresh", target, env=base_env(sb, lines))
        n = calls_for(sb, logged_name(sb, target, default))
        note(f"kind={kind} offset={offset} ps={lines}\nrc={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}\n"
             f"claude.log={sb.log_lines('claude')}")
        if kind == "expired":
            assert n == 1, (f"PROPERTY_FAILED: 期限を{-offset}秒過ぎているのに、{target} の claude が {len(running)} 個"
                            f"動いていて更新しなかった（{p.stdout.strip()}）")
        elif running:
            assert n == 0, (f"PROPERTY_FAILED: 期限の{offset}秒前で {target} の claude が {len(running)} 個動いているのに"
                            f"更新を走らせた（{p.stdout.strip()}）")
