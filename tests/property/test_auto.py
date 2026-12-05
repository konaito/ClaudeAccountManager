"""cam auto が起動するコマンドと、起動の前の更新の property test（P13、P17）。

~/.cam/bin には、呼ばれたら「launched 名前 引数」を出すだけの偽のコマンドを置き、cam auto の標準出力で起動先を見る。
"""

from __future__ import annotations

import json
import time

import pytest
from hypothesis import assume, example, given, note
from hypothesis import strategies as st

from sandbox import FAKE_CURL, FAKE_MARK, FAKE_SECURITY, Sandbox

NAMES = ["aa", "bb", "cc", "dd", "ee"]
STALE = 18000  # cam の STALE_SECONDS（5時間）
# before_after.py は、ログにこの語があれば「入口が無い」と数える。pytest は落ちた関数のソースもログに出すので、
# 語をソースにそのまま書くと、試験の失敗でも入口が無いと数えられる。実行時につなぐ
NO_ENTRANCE = "ENTRANCE" + "_MISSING"


def launched(out: str) -> str | None:
    first = out.splitlines()[0] if out else ""
    return first.split()[1] if first.startswith("launched ") else None


# ---- P13（7015d33）: 判定できないとき、上限と分かっているコマンドを起動しない ----
# 入力は CAM_TEST_USAGE の行（「名前 状態 5h 7d 5hのリセット 7dのリセット 値の時刻 [わけ]」）、今の時刻は CAM_TEST_NOW。
# 判定できない（unknown）のは、値の分かるコマンドが全部上限で、値の分からないコマンドがあるとき。
# なので値の分かる行は、5時間枠か7日枠を 100% にして作る。
# 今の cam は unknown のとき期限切れ（わけが expired）のコマンドを cam refresh で更新しようとする（#29）。
# Keychain を空のディレクトリ（CAM_TEST_KEYCHAIN）にしてトークンが無い形にし、更新を飛ばさせる。
# 直す前の版（7015d33^）にも CAM_TEST_KEYCHAIN はある。CAM_TEST_PS は無いが、直す前の版は更新をしない。
T0130 = 1795797000  # 2026-11-28 01:30 JST（issue #18 の実例の時刻）

pct = st.integers(0, 100)
future = st.integers(1, 7 * 24 * 60).map(lambda m: T0130 + m * 60)


@st.composite
def known_row(draw, name):
    """値の分かる行（取れた値か、5時間以内の控え）。5時間枠か7日枠が上限"""
    status = draw(st.sampled_from(["ok", "cached"]))
    at = T0130 if status == "ok" else T0130 - draw(st.integers(0, STALE))
    which = draw(st.sampled_from(["5h", "7d", "both"]))
    five = 100 if which in ("5h", "both") else draw(pct)
    seven = 100 if which in ("7d", "both") else draw(pct)
    return (name, status, five, seven, draw(future), draw(future), at, None)


@st.composite
def unknown_row(draw, name):
    """値の分からない行（取れず控えも無いか、5時間より前の控え）"""
    reason = draw(st.sampled_from([None, "expired"]))
    status = draw(st.sampled_from(["notoken", "limited", "error", "cached"]))
    if status != "cached":
        return (name, status, None, None, 0, 0, 0, reason)
    # 控えの5時間枠のリセットは、分からない（0）、過ぎた、まだ先のどれか
    r5 = draw(st.one_of(st.just(0), st.integers(1, 20 * 60).map(lambda m: T0130 - m * 60), future))
    at = T0130 - draw(st.integers(STALE + 1, 3 * 86400))
    return (name, status, draw(pct), draw(pct), r5, draw(st.one_of(st.just(0), future)), at, reason)


@st.composite
def unknown_rows(draw):
    n = draw(st.integers(1, len(NAMES)))
    kinds = draw(st.lists(st.booleans(), min_size=n, max_size=n))  # True は値の分からない行
    assume(any(kinds))
    rows = [draw(unknown_row(nm)) if k else draw(known_row(nm)) for nm, k in zip(NAMES, kinds)]
    default = draw(st.one_of(st.none(), st.sampled_from(NAMES[:n])))
    return rows, default


def usage_line(r) -> str:
    name, status, five, seven, r5, r7, at, reason = r
    vals = "- -" if five is None else f"{five}.0 {seven}.0"
    return f"{name} {status} {vals} {r5} {r7} {at}" + (f" {reason}" if reason else "")


def value_known(r) -> bool:
    return r[1] == "ok" or (r[1] == "cached" and T0130 - r[6] <= STALE)


def five_back(r) -> bool:
    """控えの5時間枠が戻っていて、7日枠が上限でない。リセット時刻が分からない（0）ときは 5h 0% を戻ったものに数える"""
    name, status, five, seven, r5, r7, at, reason = r
    return status == "cached" and ((0 < r5 <= T0130) or (r5 == 0 and five == 0)) and seven < 100


@given(unknown_rows())
# issue #18 の実例（2026-11-28 01:30）。agent は値が取れて 5h 100%。ほかは5時間より前の控えでトークンも期限切れ。
# 直す前は最初のコマンドの agent（上限）を起動した。rows の値は tests/auto_choice_test.sh と同じ
@example(([("agent", "ok", 100, 81, 1795798740, 1796180340, T0130, None),
           ("ceo", "cached", 0, 45, 0, 1796126340, 1795717353, "expired"),
           ("coo", "cached", 0, 49, 0, 1796021940, 1795717353, "expired"),
           ("cto", "cached", 0, 43, 0, 1796205540, 1795717353, "expired"),
           ("shared", "cached", 0, 36, 0, 1796011200, 1795718198, "expired")], None))
def test_unknown_never_launches_limited(case):
    rows, default = case
    names = [r[0] for r in rows]
    with Sandbox() as sb:
        sb.add_commands(names, default=default)
        (sb.root / "rows").write_text("".join(usage_line(r) + "\n" for r in rows))
        (sb.root / "kc").mkdir()
        (sb.root / "ps").write_text("")
        env = {"CAM_TEST_USAGE": str(sb.root / "rows"), "CAM_TEST_NOW": str(T0130),
               "CAM_TEST_KEYCHAIN": str(sb.root / "kc"), "CAM_TEST_PS": str(sb.root / "ps")}
        u = sb.run("usage", "--json", env=env)
        assert u.returncode == 0, f"{NO_ENTRANCE}: cam usage --json が動かない: {u.stderr}"
        choice = json.loads(u.stdout)["choice"]
        note(f"rows={[usage_line(r) for r in rows]} default={default} choice={choice}")
        assume(choice == "unknown")
        p = sb.run("auto", env=env)
        note(f"rc={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}\nclaude.log={sb.log_lines('claude')}")
        got = launched(p.stdout)
        assert got is not None, f"PROPERTY_FAILED: 判定できないのに何も起動しなかった（rc={p.returncode}）"
        known = {r[0] for r in rows if value_known(r)}
        assert got not in known, f"PROPERTY_FAILED: 判定できないのに、値が分かって上限の {got} を起動した"
        back = {r[0] for r in rows if not value_known(r) and five_back(r)}
        if back:
            assert got in back, f"PROPERTY_FAILED: 5時間枠が戻った控えの {sorted(back)} より先に {got} を起動した"
        assert sb.log_lines("claude") == [], "PROPERTY_FAILED: トークンが無いのに claude を走らせた"


# ---- P17（f8ab846）: cam auto の更新が、期限切れのコマンドを全部試す ----
# 直す前は、更新の対象の名前を標準入力から読むループの中で走るものに、その標準入力を渡していた。
# 偽の claude は、本物の claude -p と同じく標準入力を読み切るが、直す前の版でも claude は </dev/null で呼ばれていて、
# それだけでは落ちない（/tmp/cam48r/scratch/p17.py で実測）。ループの中で標準入力を継ぐのは security で、
# ここでは偽の security に標準入力を読み切らせる。そのため CAM_TEST_KEYCHAIN は使わず、偽の security が
# $SB/keychain.json を引く経路を通す。
# 本物の security が標準入力を読むかは、項目が無いときの経路で1回見ただけで、読まなかった。項目があるときの -w は
# 確かめていない。f8ab846 は、本物で起きた取りこぼしではなく予防の直しだった可能性が高い（#52）。
# 今の cam も、ループの中の token_valid（oauth_of から security を呼ぶ）に標準入力を渡すので、この形では落ちる（#52）。
EATS_STDIN = "[[ -t 0 ]] || cat >/dev/null\n"

# 偽の claude が source する。更新されたコマンドの Keychain の項目の expiresAt を8時間後にする。
# 項目名は、CLAUDE_CONFIG_DIR があれば sha256(パス) の先頭8桁を付けたもの（cam の oauth_of と同じ）
EXTEND_HOOK = r'''svc="Claude Code-credentials"
if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
    svc+="-$(printf %s "$CLAUDE_CONFIG_DIR" | /usr/bin/shasum -a 256 | /usr/bin/cut -c1-8)"
fi
e=$(( ($(date +%s) + 8 * 3600) * 1000 ))
/usr/bin/jq --arg s "$svc" --argjson e "$e" \
    'map(if .svc == $s then .data |= (fromjson | .claudeAiOauth.expiresAt = $e | tojson) else . end)' \
    "$SB/keychain.json" >"$SB/keychain.json.t" && mv "$SB/keychain.json.t" "$SB/keychain.json"
'''

USAGE_BODY = {"five_hour": {"utilization": 50, "resets_at": "2030-01-01T00:00:00+00:00"},
              "seven_day": {"utilization": 10.0, "resets_at": "2030-01-05T00:00:00+00:00"}}


@st.composite
def refresh_case(draw):
    expired = draw(st.lists(st.sampled_from(NAMES), min_size=1, max_size=4, unique=True))
    rest = [n for n in NAMES if n not in expired]
    # 期限内のコマンドは、値が分からない（429）か、5時間枠が残り 10% 未満（通常候補にならない）にする。
    # 通常候補があると cam auto は更新しないので
    others = draw(st.lists(st.tuples(st.sampled_from(rest), st.one_of(st.just(429), st.integers(91, 100))),
                           max_size=2, unique_by=lambda t: t[0])) if rest else []
    names = sorted(expired + [o[0] for o in others])
    default = draw(st.one_of(st.none(), st.sampled_from(names)))
    # 標準入力を読み切るのは security と、ときに curl も（2つ目のループの usage_row で呼ばれる）
    readers = ["security"] + (["curl"] if draw(st.booleans()) else [])
    return sorted(expired), others, default, readers


@pytest.mark.xfail(strict=True, reason="token_valid が標準入力を渡す穴。#52")
@given(refresh_case())
@example((["aa", "bb"], [], None, ["security"]))  # 期限切れが2つ。直す前は aa だけ更新し、bb を飛ばした
def test_auto_refresh_tries_every_target(case):
    expired, others, default, readers = case
    names = sorted(expired + [o[0] for o in others])
    with Sandbox() as sb:
        if "security" in readers:
            sb.write_fake("security", FAKE_SECURITY.replace(FAKE_MARK + "\n", FAKE_MARK + "\n" + EATS_STDIN, 1))
        if "curl" in readers:
            sb.write_fake("curl", FAKE_CURL.replace(FAKE_MARK + "\n", FAKE_MARK + "\n" + EATS_STDIN, 1))
        sb.add_commands(names, default=default)
        now = int(time.time())
        user = sb.env()["USER"]
        items = []
        for n in names:
            exp = now - 60 if n in expired else now + 3600
            items.append({"svc": sb.keychain_service(n), "acct": user, "data": {"claudeAiOauth": {
                "accessToken": f"tok-{n}", "refreshToken": "r", "expiresAt": exp * 1000,
                "refreshTokenExpiresAt": (now + 86400) * 1000}}})
            sb.api_response(f"tok-{n}", 200, USAGE_BODY)
        for n, five in others:
            if five == 429:
                sb.api_response(f"tok-{n}", 429, {"error": {"type": "rate_limit_error"}})
            else:
                sb.api_response(f"tok-{n}", 200, {**USAGE_BODY, "five_hour": {**USAGE_BODY["five_hour"], "utilization": five}})
        sb.keychain_items(items)
        (sb.root / "claude-hook").write_text(EXTEND_HOOK)
        (sb.root / "ps").write_text("")
        # CAM_TEST_PS は直す前の版（f8ab846^）にもある。本物の ps を読ませない
        p = sb.run("auto", "-p", "x", env={"CAM_TEST_PS": str(sb.root / "ps")})
        tried = [l.split(" ", 1)[0] for l in sb.log_lines("claude")]
        note(f"expired={expired} others={others} default={default} readers={readers}\n"
             f"rc={p.returncode}\nstdout={p.stdout}\nstderr={p.stderr}\nclaude.log={sb.log_lines('claude')}")
        want = sorted("-" if n == default else n for n in expired)
        assert sorted(tried) == want, f"PROPERTY_FAILED: 期限切れの {want} のうち {sorted(tried)} しか更新を試さなかった"
