"""使用率の取り方の property test（P04、P09、P11、P12）。

Keychain は偽の security（sandbox.FAKE_SECURITY）、usage API は偽の curl（sandbox.FAKE_CURL）で差し替える。
CAM_TEST_KEYCHAIN と CAM_TEST_API は使わない。直す前の版（#10、#14、#17 より前）にはこの口が無いので、
PATH の偽物なら直す前と今の版で同じ試験が走る。今の版も、CAM_TEST_* が無ければ security と curl を呼ぶ。

時刻は本物の今を使う（usage_row は CAM_TEST_NOW を読まない）。控え（~/.cam/usage-cache/<名前>）は5列の形
「5h 7d 5hのリセット 7dのリセット 取った時刻」で置く。今の版は5列の控えも読む（#41）。
"""

from __future__ import annotations

import json
import time

from hypothesis import example, given, note
from hypothesis import strategies as st

from sandbox import Sandbox

OK_BODY = {"five_hour": {"utilization": 12.0, "resets_at": "2030-01-01T00:00:00+00:00"},
           "seven_day": {"utilization": 40.0, "resets_at": "2030-01-07T00:00:00+00:00"}}


def usage_json(sb: Sandbox) -> dict:
    p = sb.run("usage", "--json")
    note(f"stdout={p.stdout}\nstderr={p.stderr}\ncurl={sb.log_lines('curl')}\nsecurity={sb.log_lines('security')}")
    assert p.returncode == 0, p.stderr
    return json.loads(p.stdout)


def account(out: dict, name: str) -> dict:
    return next(a for a in out["accounts"] if a["name"] == name)


def oauth(token: str, expires_at_s: int | None) -> dict:
    o = {"accessToken": token, "refreshToken": "r"}
    if expires_at_s is not None:
        o["expiresAt"] = expires_at_s * 1000
    return {"claudeAiOauth": o}


def put_cache(sb: Sandbox, name: str, five: int, seven: int, r5: int, r7: int, at: int) -> None:
    d = sb.cam_home / "usage-cache"
    d.mkdir(parents=True, exist_ok=True)
    (d / name).write_text(f"{five}.0 {seven}.0 {r5} {r7} {at}\n")


# ---- P04（857c836）: 429 のときは控えを使う ----
@given(five=st.integers(0, 99), seven=st.integers(0, 99), age=st.integers(0, 4 * 3600),
       r5_in=st.integers(60, 5 * 3600), r7_in=st.integers(3600, 7 * 86400))
@example(five=38, seven=15, age=600, r5_in=3600, r7_in=86400)  # 2026-11-09 の実例: 全アカウントが 429 を返した
def test_429_uses_cache(five, seven, age, r5_in, r7_in):
    with Sandbox() as sb:
        sb.add_commands(["aa"])
        now = int(time.time())
        sb.keychain_items([{"svc": sb.keychain_service("aa"), "acct": sb.env()["USER"],
                            "data": oauth("tok-aa", now + 3600)}])
        sb.api_response("tok-aa", 429, {"error": {"type": "rate_limit_error"}})
        put_cache(sb, "aa", five, seven, now + r5_in, now + r7_in, now - age)
        a = account(usage_json(sb), "aa")
        assert a.get("status") == "cached", f"429 で控えがあるのに status が {a.get('status')}"
        assert a["five_hour"] == five and a["seven_day"] == seven, f"控えの値が出ていない: {a}"
        assert "期限切れ" not in (a.get("reason") or "") and "起動すると" not in (a.get("reason") or ""), \
            f"429 なのにトークン切れの理由: {a.get('reason')}"


# ---- P09（ba23132）: Keychain の重複項目 ----
@given(others=st.lists(st.sampled_from(["unknown", "root", "x"]), min_size=1, max_size=3, unique=True),
       user_pos=st.integers(0, 3), default=st.booleans())
@example(others=["unknown"], user_pos=1, default=False)  # issue #14 の ceo: acct=unknown（mcpOAuth だけ）が先に返った
def test_keychain_duplicate_items(others, user_pos, default):
    with Sandbox() as sb:
        user = sb.env()["USER"]
        sb.add_commands(["aa"], default="aa" if default else None)
        svc = sb.keychain_service("aa")
        now = int(time.time())
        items = [{"svc": svc, "acct": o, "data": {"mcpOAuth": {"srv": {"accessToken": "m"}}}} for o in others]
        items.insert(min(user_pos, len(items)), {"svc": svc, "acct": user, "data": oauth("tok-user", now + 3600)})
        sb.keychain_items(items)
        sb.api_response("tok-user", 200, OK_BODY)
        a = account(usage_json(sb), "aa")
        assert "tok-user" in sb.log_lines("curl"), f"acct={user} のトークンで API を呼んでいない（{a}）"
        assert a.get("status", "ok") == "ok" and a["five_hour"] == 12, f"acct={user} のトークンで取れていない: {a}"


# ---- P11（180b254）: 期限切れのトークンでは API を呼ばない ----
@given(ago=st.integers(0, 30 * 86400), cache=st.sampled_from(["none", "fresh", "stale"]))
@example(ago=22 * 3600, cache="fresh")  # issue #17 の実例: 期限切れのトークンで 429 が返り、limited と出た
@example(ago=22 * 3600, cache="none")
def test_expired_token_skips_api(ago, cache):
    with Sandbox() as sb:
        sb.add_commands(["aa"])
        now = int(time.time())
        sb.keychain_items([{"svc": sb.keychain_service("aa"), "acct": sb.env()["USER"],
                            "data": oauth("tok-old", now - ago)}])
        sb.api_response("tok-old", 429, {"error": {"type": "rate_limit_error"}})
        if cache != "none":
            age = 600 if cache == "fresh" else 6 * 3600
            put_cache(sb, "aa", 0, 10, 0, now + 3 * 86400, now - age)
        a = account(usage_json(sb), "aa")
        assert "tok-old" not in sb.log_lines("curl"), "期限切れのトークンで API を呼んだ"
        assert a.get("status") in ("notoken", "cached"), f"期限切れなのに status が {a.get('status')}"
        assert "期限切れ" in (a.get("reason") or ""), f"期限切れの理由が無い: {a.get('reason')}"


# ---- P12（d2fb4fc）: 期限切れでも5時間以内の控えは使う ----
@given(ago=st.integers(0, 30 * 86400), five=st.integers(0, 99), seven=st.integers(0, 99),
       age=st.integers(0, 4 * 3600), r5_in=st.one_of(st.just(None), st.integers(60, 5 * 3600)))
@example(ago=3600, five=0, seven=10, age=600, r5_in=None)  # tests/expired_token_test.sh の 2 と同じ形
def test_expired_token_keeps_fresh_cache(ago, five, seven, age, r5_in):
    with Sandbox() as sb:
        sb.add_commands(["aa"])
        now = int(time.time())
        sb.keychain_items([{"svc": sb.keychain_service("aa"), "acct": sb.env()["USER"],
                            "data": oauth("tok-old", now - ago)}])
        sb.api_response("tok-old", 429, {"error": {"type": "rate_limit_error"}})
        put_cache(sb, "aa", five, seven, 0 if r5_in is None else now + r5_in, now + 3 * 86400, now - age)
        a = account(usage_json(sb), "aa")
        assert a.get("status") == "cached", f"期限切れでも5時間以内の控えがあるのに status が {a.get('status')}"
        assert a["five_hour"] == five and a["seven_day"] == seven, f"控えの値が出ていない: {a}"
