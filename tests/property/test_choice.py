"""cam auto の選び方の property test（P05、P06、P10、P27、P28）。

入力は CAM_TEST_USAGE の行（collect_usage と同じ「名前 状態 5h 7d 5hのリセット 7dのリセット 値の時刻 [わけ Fable Fableのリセット]」）、
今の時刻は CAM_TEST_NOW で渡し、cam usage --json の choice と best を見る。API・Keychain・控えは使わない。
直す前の版（#11 の 3a73cae 以降）にも同じ入口がある。

性質は選び方を作り直して比べるのではなく、選んだ結果が満たすべき条件で書く。
条件の計算は、浮動小数の誤差を持ち込まないよう fractions.Fraction で行う。
"""

from __future__ import annotations

import json
from fractions import Fraction as F

from hypothesis import assume, example, given, note
from hypothesis import strategies as st

from sandbox import Sandbox

NOW = 1795671753  # 2026-11-26 14:42 JST（tests/auto_choice_test.sh と同じ）
DH, DW, RR, RH = F(1, 10), F(2, 100), F(15, 100), 24
STALE = 18000
NAMES = ["aa", "bb", "cc", "dd", "ee"]


def choose(rows: list[str], env: dict | None = None) -> dict:
    with Sandbox() as sb:
        (sb.root / "rows").write_text("\n".join(rows) + "\n")
        e = {"CAM_TEST_USAGE": str(sb.root / "rows"), "CAM_TEST_NOW": str(NOW)}
        e.update(env or {})
        p = sb.run("usage", "--json", env=e)
        note(f"rows={rows}\nstdout={p.stdout}\nstderr={p.stderr}")
        assert p.returncode == 0, p.stderr
        return json.loads(p.stdout)


def reserve(r7: int) -> F:
    """保護枠 R。7日枠のリセットが分からない（0）ときは RR"""
    if r7 <= 0:
        return RR
    hours = F(max(r7 - NOW, 0), 3600)
    return RR * min(F(1), hours / RH)


# 7日枠のリセットは「分からない」か「今から整数時間後」にして、保護枠を正確な分数で出せるようにする
reset7 = st.one_of(st.just(0), st.integers(1, 200).map(lambda h: NOW + h * 3600))
reset5 = st.one_of(st.just(0), st.integers(1, 300).map(lambda m: NOW + m * 60))


@st.composite
def ok_rows(draw, min_size=1):
    n = draw(st.integers(min_size, len(NAMES)))
    rows = []
    for name in NAMES[:n]:
        five = draw(st.integers(0, 100))
        seven = draw(st.integers(0, 100))
        rows.append((name, five, seven, draw(reset5), draw(reset7)))
    return rows


def as_line(name, five, seven, r5, r7, status="ok", at=NOW) -> str:
    return f"{name} {status} {five}.0 {seven}.0 {r5} {r7} {at}"


# ---- P05（1e7422c）: 整数の使用率の境目 ----
@given(ok_rows())
@example([("aa", 90, 83, 0, 0)])  # 5h 90% は ΔH ちょうど。直す前は 1-0.90 < 0.10 で通常候補から外れた
def test_integer_boundary_is_normal(rows):
    usable = [r for r in rows if r[1] < 100 and r[2] < 100]
    exact_normal = [r for r in usable
                    if 1 - F(r[1], 100) >= DH and (1 - F(r[2], 100)) - DW >= reserve(r[4])]
    out = choose([as_line(*r) for r in rows])
    if exact_normal:
        assert out["choice"] == "normal", f"正確には通常候補 {[r[0] for r in exact_normal]} があるのに {out['choice']}"
        assert out["best"] in {r[0] for r in exact_normal}
    else:
        assert out["choice"] != "normal"


# ---- P06（1e7422c）: フォールバックの順位 ----
def fallback_rank(r) -> int:
    name, five, seven, r5, r7 = r
    h, w, res = 1 - F(five, 100), 1 - F(seven, 100), reserve(r7)
    enough = h >= DH and w >= DW
    newly_breaks = w >= res and w - DW < res
    return (0 if enough else 2) + (1 if newly_breaks else 0)


def fallback_score(r) -> F:
    name, five, seven, r5, r7 = r
    h, w = 1 - F(five, 100), 1 - F(seven, 100)
    return 3 * DW / w + DH / h


def is_exact_normal(r) -> bool:
    name, five, seven, r5, r7 = r
    return five < 100 and seven < 100 and 1 - F(five, 100) >= DH and (1 - F(seven, 100)) - DW >= reserve(r7)


@st.composite
def fallback_rows(draw):
    """通常候補の無い行の並び（cam に渡す前に、行ごとに正確な条件で通常候補を除く）。使えるコマンドを1つ以上入れる"""
    n = draw(st.integers(2, len(NAMES)))
    rows = []
    for name in NAMES[:n]:
        # 5時間枠が 91% 以上か、7日枠が 84% 以上（保護枠が最大のときに割る）の行を作り、残った通常候補を除く
        five_seven = st.one_of(st.tuples(st.integers(91, 100), st.integers(0, 100)),
                               st.tuples(st.integers(0, 100), st.integers(84, 100)))
        r = draw(st.builds(lambda fs, r5, r7: (name, fs[0], fs[1], r5, r7), five_seven, reset5, reset7)
                 .filter(lambda r: not is_exact_normal(r)))
        rows.append(r)
    assume(any(r[1] < 100 and r[2] < 100 for r in rows))
    return rows


@given(fallback_rows())
# aa も bb も 5h 95% で次の作業ぶんが無い（順位 2）。aa の7日枠は使っても保護枠を割らず、bb はすでに割っている。
# 同じ順位なのでスコア（aa 2.12、bb 2.6）の小さい aa を選ぶはずが、直す前は「すでに割っている」bb を先にした
@example([("aa", 95, 50, 0, 0), ("bb", 95, 90, 0, 0)])
def test_fallback_rank_is_minimal(rows):
    out = choose([as_line(*r) for r in rows])
    assume(out["choice"] == "fallback")
    cands = [r for r in rows if r[1] < 100 and r[2] < 100]
    best = next(r for r in cands if r[0] == out["best"])
    key = lambda r: (fallback_rank(r), fallback_score(r))
    low = min(key(r) for r in cands)
    # 順位は正確に一致し、スコアは awk の浮動小数との差だけ許す
    assert fallback_rank(best) == low[0], \
        f"{best[0]} の順位 {fallback_rank(best)} は最小 {low[0]} ではない（{[(r[0], fallback_rank(r)) for r in cands]}）"
    assert float(fallback_score(best)) <= float(low[1]) + 1e-9, \
        f"同じ順位で {best[0]} のスコア {float(fallback_score(best)):.4f} は最小 {float(low[1]):.4f} ではない"


# ---- P10（ba23132）: 5時間より前の控え ----
@st.composite
def mixed_rows(draw):
    n = draw(st.integers(1, len(NAMES)))
    rows = []
    for name in NAMES[:n]:
        status = draw(st.sampled_from(["ok", "cached"]))
        age = 0 if status == "ok" else draw(st.integers(0, 20 * 3600))
        rows.append((name, draw(st.integers(0, 100)), draw(st.integers(0, 100)), draw(reset5), draw(reset7),
                     status, NOW - age))
    return rows


@given(mixed_rows())
# issue #14 の実例: 9時間前の控えの ceo（5h 0%）を選んだ
@example([("aa", 0, 17, 0, 1796126400, "cached", 1795637731), ("bb", 10, 10, 1795678800, 1796205600, "ok", NOW)])
def test_stale_cache_never_best(rows):
    out = choose([as_line(*r) for r in rows])
    stale = {r[0] for r in rows if r[5] == "cached" and NOW - r[6] > STALE}
    assert out["best"] not in stale, f"5時間より前の控えの {out['best']} を選んだ"


# ---- P27（eeedd56）、P28（2b3f191）: Fable の週枠 ----
@st.composite
def fable_rows(draw):
    rows = draw(ok_rows())
    out = []
    for r in rows:
        fable = draw(st.one_of(st.none(), st.integers(0, 100)))
        out.append((*r, fable))
    return out


def fable_line(r, with_fable=True) -> str:
    name, five, seven, r5, r7, fable = r
    base = as_line(name, five, seven, r5, r7)
    if with_fable and fable is not None:
        return f"{base} - {fable}.0 {r7}"
    return f"{base} - - 0"


@given(fable_rows())
# issue #41 の実例の形: ceo は空いているが Fable の週枠が 100%
@example([("aa", 10, 10, 0, 1796731199, 100), ("bb", 50, 50, 0, 1796731199, 20)])
def test_fable_full_never_best_for_fable(rows):
    out = choose([fable_line(r) for r in rows], env={"ANTHROPIC_MODEL": "claude-fable-5-2"})
    full = {r[0] for r in rows if r[5] is not None and r[5] >= 100}
    assert out["best"] not in full, f"Fable で起動するのに、Fable の週枠が 100% の {out['best']} を選んだ"


@given(fable_rows(), st.sampled_from(["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]))
# issue #43 の形: Opus で起動するなら、Fable の週枠が 100% の aa も選べる
@example([("aa", 10, 10, 0, 1796731199, 100), ("bb", 50, 50, 0, 1796731199, 20)], "claude-opus-5-5")
def test_fable_ignored_for_other_models(rows, model):
    env = {"ANTHROPIC_MODEL": model}
    with_f = choose([fable_line(r) for r in rows], env=env)
    without = choose([fable_line(r, with_fable=False) for r in rows], env=env)
    assert (with_f["choice"], with_f["best"]) == (without["choice"], without["best"]), \
        f"{model} で起動するのに、Fable の週枠で選ぶ結果が変わった"


# ---- issue #61: Fable の週枠を見るときも、見ている週枠のそれぞれで保護枠を残す ----
@st.composite
def fable_reset_rows(draw):
    """Fable の週枠のリセット時刻を、全モデルの週枠と別に選ぶ"""
    rows = draw(ok_rows())
    return [(*r, draw(st.integers(0, 100)), draw(reset7)) for r in rows]


@given(fable_reset_rows())
# A2b の形: 全モデルの週枠 84%（5日後にリセット）、Fable の週枠 85%（1時間後にリセット）
@example([("aa", 0, 84, 0, NOW + 120 * 3600, 85, NOW + 3600)])
# 逆向き: 全モデルの週枠 95%（1時間後にリセット）、Fable の週枠 90%（5日後にリセット）
@example([("aa", 0, 95, 0, NOW + 3600, 90, NOW + 120 * 3600)])
def test_fable_normal_keeps_both_reserves(rows):
    out = choose([f"{as_line(*r[:5])} - {r[5]}.0 {r[6]}" for r in rows], env={"ANTHROPIC_MODEL": "claude-fable-5-2"})
    if out["choice"] != "normal":
        return
    name, five, seven, r5, r7, fable, rf = next(r for r in rows if r[0] == out["best"])
    assert (1 - F(seven, 100)) - DW >= reserve(r7), f"{name} は全モデルの週枠で保護枠を割るのに通常候補で選んだ"
    assert (1 - F(fable, 100)) - DW >= reserve(rf), f"{name} は Fable の週枠で保護枠を割るのに通常候補で選んだ"
