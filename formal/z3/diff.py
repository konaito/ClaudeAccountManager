"""choose.py のモデルと本物の choose_of（cam の awk）を突き合わせる（issue #49）。

境界に寄せた入力を作り、本物の choose_of の出力（mode と名前と時刻）と、z3 のモデルを同じ入力で評価した値を比べる。
モデルは実数、awk は倍精度なので、ずれが出たらその入力を出す。cam は書き換えず、末尾の case より前を source して呼ぶ。

使い方: uv run --with z3-solver python formal/z3/diff.py [件数] [乱数の種]
"""
import os
import random
import subprocess
import sys
import tempfile
from fractions import Fraction

from z3 import RealVal, IntVal, BoolVal, substitute, simplify, Real

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import choose as C  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CAM = os.path.join(ROOT, "cam")

PCTS = ["0", "0.5", "10", "50", "79.99", "80", "84", "85", "89.9999999", "90", "90.0000001", "90.5",
        "97.99", "98", "98.0000001", "99", "99.99", "99.9999999", "100", "100.5", "150"]
STS = ["ok", "ok", "ok", "cached", "cached", "limited", "notoken", "error"]


def pct(rng):
    if rng.random() < 0.7:
        return rng.choice(PCTS)
    return f"{rng.uniform(0, 100):.{rng.choice([0, 1, 4, 12])}f}"


def t_rel(rng, now):
    c = rng.choice([0, 0, -1, 1, 60, 3600, 6 * 3600, 23 * 3600, 24 * 3600, 25 * 3600, 3 * 86400, 7 * 86400, "r"])
    if c == 0:
        return "0"
    if c == "r":
        return str(now + rng.randint(-86400, 8 * 86400))
    return str(now + c)


def gen_row(rng, i, now):
    name = f"c{i}"
    st = rng.choice(STS)
    why = rng.choice(["-", "-", "expired"])
    if st not in ("ok", "cached"):
        return f"{name} {st} - - 0 0 0 {why} - 0"
    at = str(now) if st == "ok" else str(now - rng.choice([0, 3600, 17999, 18000, 18001, 40000]))
    fb = "-" if rng.random() < 0.4 else pct(rng)
    rf = "0" if fb == "-" else t_rel(rng, now)
    if st == "ok":
        why = "-"
    return f"{name} {st} {pct(rng)} {pct(rng)} {t_rel(rng, now)} {t_rel(rng, now)} {at} {why} {fb} {rf}"


def model_eval(rows_txt, now, M, rows, nowv):
    """z3 のモデルに具体的な値を入れて評価する"""
    subs = [(nowv, RealVal(now))]
    for r, line in zip(rows, rows_txt):
        f = line.split()
        st = {"ok": 0, "cached": 1}.get(f[1], 2)
        num = lambda x: RealVal(str(Fraction(x))) if x not in ("-",) else RealVal(0)  # noqa: E731
        subs += [(r.st, IntVal(st)), (r.p5, num(f[2])), (r.p7, num(f[3])), (r.r5, num(f[4])), (r.r7, num(f[5])),
                 (r.at, num(f[6])), (r.fb, RealVal(-1) if f[8] == "-" else num(f[8])), (r.rf, num(f[9])),
                 (r.expired, BoolVal(f[7] == "expired"))]
    mode = simplify(substitute(M["mode"], *subs)).as_long()
    best = simplify(substitute(M["best"], *subs)).as_long()
    rat = simplify(substitute(M["rat"], *subs))
    names = ["normal", "fallback", "unknown", "none", "none"]
    if mode in (0, 1):
        return f"{names[mode]} c{best}"
    if mode == 2:
        return "unknown"
    if mode == 3:
        v = Fraction(str(rat.as_fraction()))
        return f"none c{best} {int(v) if v.denominator == 1 else float(v)}"
    return "none - 0"


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 49
    rng = random.Random(seed)
    now = 1795671753
    cases = []
    for _ in range(n):
        k = rng.randint(1, C.N)
        cases.append([gen_row(rng, i, now) for i in range(k)])
    # 本物の choose_of を1つの bash でまとめて走らせる
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "cam-funcs.sh")
        with open(CAM) as fsrc, open(src, "w") as fdst:
            for line in fsrc:
                if line.startswith('case "${1:-}" in'):
                    break
                fdst.write(line)
        inp = os.path.join(d, "cases")
        with open(inp, "w") as f:
            for c in cases:
                f.write("\n".join(c) + "\n===\n")
        script = f'''set +eu; source "{src}"; set +eu
buf=""
while IFS= read -r line; do
  if [[ "$line" == "===" ]]; then printf '%s' "$buf" | CAM_TEST_NOW={now} choose_of; buf=""; else buf+="$line"$'\\n'; fi
done < "{inp}"'''
        env = dict(os.environ, HOME=d)
        out = subprocess.run(["bash", "-c", script], capture_output=True, text=True, env=env, check=True).stdout.splitlines()
    assert len(out) == len(cases), (len(out), len(cases))
    # z3 のモデル（N 行ぶん）。行が少ないケースは、残りを値の分からない行で埋めずに、その行数のモデルを使う
    models = {}
    for k in range(1, C.N + 1):
        rows = [C.Row(i, f"d{k}_") for i in range(k)]
        nowv = Real(f"now_d{k}")
        models[k] = (C.model(rows, nowv), rows, nowv)
    bad = 0
    for c, got in zip(cases, out):
        M, rows, nowv = models[len(c)]
        want = model_eval(c, now, M, rows, nowv)
        g = got.split()
        w = want.split()
        same = g[:2] == w[:2] and (len(g) < 3 or float(g[2]) == float(w[2]))
        if not same:
            bad += 1
            if bad <= 10:
                print("ずれ:", "awk=" + got, "model=" + want)
                for line in c:
                    print("   ", line)
    modes = {}
    for o in out:
        modes[o.split()[0]] = modes.get(o.split()[0], 0) + 1
    print(f"{len(cases)} 件を突き合わせ、ずれ {bad} 件。awk の mode の内訳: {modes}（種 {seed}）")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
