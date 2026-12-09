"""cam auto の選び方（choose_of、fallback_of、mask_fable、auto_refresh_targets）を z3 で検査する（issue #49）。

モデルは cam の awk を1行ずつ書き写したもの（行番号は 00d59a1 の cam）。数は実数（Real）で扱う。
awk の倍精度とのずれは、diff.py が本物の awk とこのモデルを突き合わせて見る。

使い方: uv run --with z3-solver python formal/z3/choose.py   （全部通れば終了コード 0）
"""
import sys
from z3 import (Real, Bool, If, And, Or, Not, Implies, Solver, sat, unsat, RealVal, IntVal, Int, ToInt, simplify)

# cam 82〜91行の定数
RR = RealVal("0.15")      # RESERVE_RATE
RH = RealVal(24)          # RESERVE_HOURS
WW = RealVal(3)           # WEEKLY_WEIGHT
DH = RealVal("0.10")      # EST_FIVE
DW = RealVal("0.02")      # EST_WEEK
STALE = RealVal(18000)    # STALE_SECONDS
EPS = RealVal("1e-9")     # choose_of 997・1006行の余裕
DMIN = RealVal("1e-6")    # choose_of 998行

N = 3  # 行の数。モデル検査は N 行の全部の値（実数）について行う


class Row:
    """collect_usage の1行。st は 0=ok、1=cached、2=それ以外（limited・notoken・error）"""

    def __init__(self, i, tag=""):
        # i は行の番号（コマンド順）。tag は変数の名前を分けるためのもの（同じ名前の z3 の変数は同じ変数になる）
        self.i = i
        n = f"{tag}{i}"
        self.st = Int(f"st{n}")
        self.p5 = Real(f"p5_{n}")    # $3
        self.p7 = Real(f"p7_{n}")    # $4
        self.r5 = Real(f"r5_{n}")    # $5
        self.r7 = Real(f"r7_{n}")    # $6
        self.at = Real(f"at_{n}")    # $7
        self.fb = Real(f"fb_{n}")    # $9。"-" は -1（choose_of 978行）
        self.rf = Real(f"rf_{n}")    # $10
        self.expired = Bool(f"exp_{n}")  # $8 == "expired"

    def domain(self):
        # st は3通り。Fable の週枠は分からない（-1）か 0 以上（usage_of は数か - しか出さない）
        return And(self.st >= 0, self.st <= 2, Or(self.fb == -1, self.fb >= 0))


def reserve(rw, now):
    """保護枠 R（choose_of の reserve()）。リセット時刻が分からなければ RR"""
    tw = If(rw > 0, (rw - now) / 3600, RH)
    tw = If(tw < 0, RealVal(0), tw)
    f = tw / RH
    f = If(f > 1, RealVal(1), f)
    return RR * f


def model(rows, now):
    """choose_of（972〜1018行）の書き写し。返り値は辞書"""
    unknown = False
    nname, ns = IntVal(-1), RealVal(0)
    fname, fk, fs = IntVal(-1), IntVal(0), RealVal(0)
    rname, rat = IntVal(-1), RealVal(0)
    info = []
    for r in rows:
        is_ok = r.st == 0
        is_cached = r.st == 1
        # 975〜976行
        unk = Or(Not(Or(is_ok, is_cached)), And(is_cached, now - r.at > STALE))
        known = Not(unk)
        fb = r.fb
        # 979行
        limited = And(known, Or(r.p5 >= 100, r.p7 >= 100, fb >= 100))
        # 981〜985行
        bad5 = And(r.p5 >= 100, Not(r.r5 > 0))
        bad7 = And(r.p7 >= 100, Not(r.r7 > 0))
        badf = And(fb >= 100, Not(r.rf > 0))
        bad = Or(bad5, bad7, badf)
        t = RealVal(0)
        t = If(And(r.p5 >= 100, r.r5 > 0), r.r5, t)
        t = If(And(r.p7 >= 100, r.r7 > 0, r.r7 > t), r.r7, t)
        t = If(And(fb >= 100, r.rf > 0, r.rf > t), r.rf, t)
        take_r = And(limited, Not(bad), Or(rname == -1, t < rat))
        rname = If(take_r, IntVal(r.i), rname)
        rat = If(take_r, t, rat)
        usable = And(known, Not(limited))
        # reserve() と、W・R の決め方（#61 の後の choose_of）
        h = 1 - r.p5 / 100
        w0 = 1 - r.p7 / 100
        res7 = reserve(r.r7, now)
        wf = 1 - fb / 100
        resf = reserve(r.rf, now)
        use_f = And(fb >= 0, wf < w0)
        w = If(use_f, wf, w0)
        res = If(use_f, resf, res7)
        # keep: 見ている週枠のどれでも使った後に保護枠を残せる。fresh: 使うと新しく保護枠を割る枠がある（#61）
        keep = And(w0 - DW + EPS >= res7, Or(fb < 0, wf - DW + EPS >= resf))
        fresh = Or(And(w0 + EPS >= res7, w0 - DW + EPS < res7),
                   And(fb >= 0, wf + EPS >= resf, wf - DW + EPS < resf))
        normal = And(usable, h + EPS >= DH, keep)
        d = w - res
        d = If(d < DMIN, DMIN, d)
        sN = WW * DW / d + DH / h
        take_n = And(normal, Or(nname == -1, sN < ns))
        nname = If(take_n, IntVal(r.i), nname)
        ns = If(take_n, sN, ns)
        # 1006〜1008行
        fbk = And(usable, Not(normal))
        k = If(And(h + EPS >= DH, w + EPS >= DW), IntVal(0), IntVal(2)) + If(fresh, IntVal(1), IntVal(0))
        sF = WW * DW / w + DH / h
        take_f = And(fbk, Or(fname == -1, k < fk, And(k == fk, sF < fs)))
        fname = If(take_f, IntVal(r.i), fname)
        fk = If(take_f, k, fk)
        fs = If(take_f, sF, fs)
        unknown = Or(unknown, unk)
        info.append(dict(unk=unk, known=known, limited=limited, usable=usable, normal=normal, fbk=fbk,
                         h=h, w=w, w0=w0, wf=wf, res=res, res7=res7, resf=resf, d=d, sN=sN, sF=sF, k=k, t=t, bad=bad,
                         is_ok=is_ok, is_cached=is_cached))
    # END（1011〜1016行）。mode: 0=normal 1=fallback 2=unknown 3=none（名前あり） 4=none - 0
    mode = If(nname != -1, IntVal(0), If(fname != -1, IntVal(1), If(unknown, IntVal(2), If(rname != -1, IntVal(3), IntVal(4)))))
    best = If(mode == 0, nname, If(mode == 1, fname, If(mode == 3, rname, IntVal(-1))))
    return dict(mode=mode, best=best, nname=nname, fname=fname, rname=rname, rat=rat, info=info, unknown=unknown)


def sel(info, idx, key):
    """info[idx][key]（idx は z3 の式）"""
    e = info[0][key]
    for j in range(1, len(info)):
        e = If(idx == j, info[j][key], e)
    return e


results = []


def check(name, prop, rows, now, extra=None):
    s = Solver()
    s.set("timeout", 600000)
    for r in rows:
        s.add(r.domain())
    if extra is not None:
        s.add(extra)
    s.add(Not(prop))
    res = s.check()
    if res == unsat:
        verdict = "証明"
    elif res == sat:
        verdict = "反例"
    else:
        verdict = "決まらない（" + str(res) + "）"
    results.append((name, verdict))
    print(f"{verdict:6} {name}")
    if res == sat:
        m = s.model()
        for r in rows:
            vals = {k: m.eval(getattr(r, k), model_completion=True) for k in ("st", "p5", "p7", "r5", "r7", "at", "fb", "rf")}
            print("       row", r.i, {k: str(v) for k, v in vals.items()})
        print("       now", m.eval(now, model_completion=True))
    return res


def main():
    rows = [Row(i) for i in range(N)]
    now = Real("now")
    M = model(rows, now)
    info, mode, best = M["info"], M["mode"], M["best"]
    chosen = Or(mode == 0, mode == 1)

    # 空の証明を防ぐ: 前提に置く mode と通常候補・保護枠の候補が、どれも実際に起きうることを確かめる
    for mv, label in ((0, "normal"), (1, "fallback"), (2, "unknown"), (3, "none（名前あり）"), (4, "none - 0")):
        s0 = Solver()
        for r in rows:
            s0.add(r.domain())
        s0.add(mode == mv)
        ok = s0.check() == sat
        results.append((f"前提の確認: mode が {label} になる入力がある", "証明" if ok else "反例"))
        print(("証明  " if ok else "反例  "), f"前提の確認: mode が {label} になる入力がある")

    # A1 選ぶコマンドは値が分かり、どの枠も100%未満
    check("A1 normal・fallback で選ぶコマンドは値が分かり、全部の枠が100%未満",
          Implies(chosen, And(best >= 0, best < N, sel(info, best, "known"),
                              Or(*[And(best == j, rows[j].p5 < 100, rows[j].p7 < 100, rows[j].fb < 100) for j in range(N)]))),
          rows, now)
    # A2 normal は保護枠を残す（書かれた式。W と R は少ないほうの週枠のもの）
    check("A2 normal で選ぶコマンドは H+1e-9 >= ΔH かつ W-ΔW+1e-9 >= R",
          Implies(mode == 0, And(sel(info, best, "h") + EPS >= DH, sel(info, best, "w") - DW + EPS >= sel(info, best, "res"))),
          rows, now)
    # A3 通常候補があれば normal
    check("A3 通常候補が1つでもあれば normal",
          Implies(Or(*[i["normal"] for i in info]), mode == 0), rows, now)
    # A4 normal はスコア最小、同点は先
    a4 = []
    for b in range(N):
        conds = []
        for j in range(N):
            if j < b:
                conds.append(Implies(info[j]["normal"], info[b]["sN"] < info[j]["sN"]))
            elif j > b:
                conds.append(Implies(info[j]["normal"], info[b]["sN"] <= info[j]["sN"]))
        a4.append(Implies(And(mode == 0, best == b), And(info[b]["normal"], *conds)))
    check("A4 normal の選択はスコア最小で、同点はコマンド順で先", And(*a4), rows, now)
    # A5 fallback は (k, s) の辞書式最小、同点は先
    a5 = []
    for b in range(N):
        conds = []
        for j in range(N):
            if j == b:
                continue
            lt = Or(info[b]["k"] < info[j]["k"], And(info[b]["k"] == info[j]["k"], info[b]["sF"] < info[j]["sF"]))
            le = Or(lt, And(info[b]["k"] == info[j]["k"], info[b]["sF"] == info[j]["sF"]))
            conds.append(Implies(info[j]["fbk"], lt if j < b else le))
        a5.append(Implies(And(mode == 1, best == b), And(info[b]["fbk"], *conds)))
    check("A5 fallback の選択は (k, スコア) の辞書式で最小、同点はコマンド順で先", And(*a5), rows, now)
    # A6 none・unknown のときは使えるコマンドが無い。none のときは値の分からないコマンドも無い
    check("A6a unknown か none なら、値の分かる使えるコマンドは無い",
          Implies(Or(mode == 2, mode == 3, mode == 4), And(*[Not(i["usable"]) for i in info])), rows, now)
    check("A6b none なら、値の分からないコマンドも無い",
          Implies(Or(mode == 3, mode == 4), And(*[Not(i["unk"]) for i in info])), rows, now)
    # A7 none の時刻は、リセット時刻の分かる上限の行の t の最小
    a7 = []
    for b in range(N):
        conds = [Implies(And(info[j]["limited"], Not(info[j]["bad"])), M["rat"] <= info[j]["t"]) for j in range(N)]
        a7.append(Implies(And(mode == 3, best == b), And(info[b]["limited"], Not(info[b]["bad"]), M["rat"] == info[b]["t"], *conds)))
    a7.append(Implies(mode == 4, And(*[Not(And(i["limited"], Not(i["bad"]))) for i in info])))
    check("A7 none の時刻は、リセット時刻の分かる上限のコマンドの戻る時刻の最小", And(*a7), rows, now)
    # A8 分母が正
    check("A8 スコアの分母は正（normal は d と h、fallback は w と h）",
          And(*[And(Implies(i["normal"], And(i["d"] > 0, i["h"] > 0)), Implies(i["fbk"], And(i["w"] > 0, i["h"] > 0))) for i in info]),
          rows, now)
    # A9 unknown のとき、fallback_of の候補（ok でも5時間以内の cached でもない行。fallback_of 948行）は空でない
    fb_cand = [Not(Or(i["is_ok"], And(i["is_cached"], now - rows[k].at <= STALE))) for k, i in enumerate(info)]
    check("A9a choose_of が unknown なら fallback_of の候補は空でない",
          Implies(mode == 2, Or(*fb_cand)), rows, now)
    check("A9b fallback_of の候補は、どれも choose_of が値を使えない行（上限と分かっている行を含まない）",
          And(*[Implies(fb_cand[k], info[k]["unk"]) for k in range(N)]), rows, now)
    # A10 mask_fable（9列目を - にする）で、使える行は減らない
    rows2 = [Row(i, "m") for i in range(N)]
    # 2組の変数が別物であることを確かめる（同じ名前だと検査が空になる）
    assert str(rows2[0].fb) != str(rows[0].fb)
    same = And(*[And(rows2[i].st == rows[i].st, rows2[i].p5 == rows[i].p5, rows2[i].p7 == rows[i].p7, rows2[i].r5 == rows[i].r5,
                     rows2[i].r7 == rows[i].r7, rows2[i].at == rows[i].at, rows2[i].fb == -1) for i in range(N)])
    M2 = model(rows2, now)
    check("A10a Fable の週枠を見ない（mask）と、使える行は減らない",
          Implies(same, And(*[Implies(info[i]["usable"], M2["info"][i]["usable"]) for i in range(N)])), rows + rows2, now)
    check("A10b Fable の週枠を見ないと、通常候補は減らない（参考: 保護枠の時刻が変わる）",
          Implies(same, And(*[Implies(info[i]["normal"], M2["info"][i]["normal"]) for i in range(N)])), rows + rows2, now)
    check("A10c Fable の週枠を見ないと、mode が使える（normal・fallback）から使えない（unknown・none）に変わらない",
          Implies(And(same, Or(mode == 0, mode == 1)), Or(M2["mode"] == 0, M2["mode"] == 1)), rows + rows2, now)
    # A2b 見ている週枠のそれぞれで保護枠を残すか（README の目的の読み方）。保護枠は、モデルと別に検査の側で書く
    a2b = []
    a2c = []
    for b in range(N):
        r = rows[b]
        tw7 = If(r.r7 > 0, (r.r7 - now) / 3600, RH)
        tw7 = If(tw7 < 0, RealVal(0), tw7)
        f7 = If(tw7 / RH > 1, RealVal(1), tw7 / RH)
        res7 = RR * f7
        a2b.append(Implies(And(mode == 0, best == b), info[b]["w0"] - DW + EPS >= res7))
        twf = If(r.rf > 0, (r.rf - now) / 3600, RH)
        twf = If(twf < 0, RealVal(0), twf)
        ff = If(twf / RH > 1, RealVal(1), twf / RH)
        a2c.append(Implies(And(mode == 0, best == b, r.fb >= 0), (1 - r.fb / 100) - DW + EPS >= RR * ff))
    check("A2b normal で選ぶコマンドは、全モデルの週枠でも W7-ΔW >= R7（Fable を見るときも）", And(*a2b), rows, now)
    check("A2c normal で選ぶコマンドは、Fable の週枠を見るとき Fable の週枠でも Wf-ΔW >= Rf", And(*a2c), rows, now)
    # A11 auto_refresh_targets（1531〜1534行）の行は choose_of が値を使えない行
    targets = [And(rows[k].expired, Not(Or(info[k]["is_ok"], And(info[k]["is_cached"], now - rows[k].at <= STALE)))) for k in range(N)]
    check("A11 auto_refresh_targets の行は、どれも choose_of が値を使えない行",
          And(*[Implies(targets[k], info[k]["unk"]) for k in range(N)]), rows, now)

    # A12 期限切れの判定の一致（整数）。ms は expiresAt（ミリ秒、実数）、now は epoch 秒（0 以上の整数）
    ms = Real("ms")
    nowi = Int("nowi")
    fl_ms = ToInt(ms)                       # jq の floor（ToInt は床関数）
    bash_div = If(fl_ms >= 0, fl_ms / 1000, -((-fl_ms) / 1000))  # bash の整数の割り算は 0 に向けて切り捨て
    usage_expired = bash_div <= nowi        # usage_of 836〜837行
    jq_exp = ToInt(ms / 1000)               # token_valid 1539行・refresh_one 1435行（. / 1000 | floor）
    token_valid = jq_exp > nowi             # token_valid 1540行
    s = Solver()
    s.add(nowi >= 0)
    s.add(Not(usage_expired == Not(token_valid)))
    r = s.check()
    results.append(("A12a usage_of の期限切れ ⇔ token_valid が偽", "証明" if r == unsat else "反例"))
    print(("証明  " if r == unsat else "反例  "), "A12a usage_of の期限切れ ⇔ token_valid が偽", "" if r == unsat else s.model())
    # refresh_one: 期限切れ（usage_of）なら「期限内」で飛ばさず（1441行）、動いている claude がいても飛ばさない（1466行）
    later = Int("later")  # refresh_one の now（usage_of より後に取る）
    s = Solver()
    s.add(nowi >= 0, later >= nowi)
    s.add(usage_expired)
    s.add(Or(jq_exp - 300 > later, jq_exp > later))
    r = s.check()
    results.append(("A12b usage_of が期限切れとしたコマンドを、refresh_one は期限内や動いている claude で飛ばさない", "証明" if r == unsat else "反例"))
    print(("証明  " if r == unsat else "反例  "), "A12b usage_of が期限切れとしたコマンドを、refresh_one は期限内や動いている claude で飛ばさない")

    bad = [n for n, v in results if v != "証明"]
    print(f"\n{len(results) - len(bad)}/{len(results)} 件が証明。証明でないもの: {bad}")
    # 反例になると分かっているもの。A2b と A10b は #61 で、見ている週枠のそれぞれで保護枠を残す形にして直した。
    # これと違う結果になったら終了コード 1
    expected = set()
    if set(bad) == expected:
        print("見込みどおり（反例は無い。A2b と A10b は issue #61 で直った）")
        return 0
    print("見込みと違う。見込みの反例:", sorted(expected))
    return 1


if __name__ == "__main__":
    sys.exit(main())
