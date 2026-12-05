"""L2（cam remove がプロファイルの外を消さない）と L5（Fable の名前を含むモデルでは Fable の週枠を見る）の検査（issue #49）。

L2: valid_name（cam 96行）の正規表現 ^[a-z][a-z0-9_-]*$ に合う文字列は、/ を含まず、. でも .. でもないことを
    z3 の文字列と正規表現の理論で証明する。bash の [[ =~ ]] は ERE で、この式には ERE と z3 で意味の違う記号が無い。
    ロケールによって [a-z] が英小文字以外を含むことがあるので、bash の [[ =~ ]] で全部の1バイト文字と
    英小文字で始まる2文字を試し、z3 のモデルと同じ答えになることも確かめる。
L5: watches_fable_v（1286〜1298行）に、fable を含む名前（大文字小文字、[1m] の有無、前後の語）と別名
    （opus・sonnet・haiku と ANTHROPIC_DEFAULT_*_MODEL）の組を全部渡し、1 が返ることを見る（有界検査）。

使い方: uv run --with z3-solver python formal/misc/names.py
"""
import itertools
import os
import subprocess
import sys
import tempfile

from z3 import (Re, Range, Concat, Star, Union, InRe, String, StringVal, Solver, unsat, sat, AllChar, ReSort, StringSort, Intersect)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CAM = os.path.join(ROOT, "cam")


def cam_src(d):
    src = os.path.join(d, "cam-funcs.sh")
    with open(CAM) as fsrc, open(src, "w") as fdst:
        for line in fsrc:
            if line.startswith('case "${1:-}" in'):
                break
            fdst.write(line)
    return src


def l2():
    lower = Range("a", "z")
    tail = Union(lower, Range("0", "9"), Re("_"), Re("-"))
    name_re = Concat(lower, Star(tail))
    s = String("s")
    anyc = Star(AllChar(ReSort(StringSort())))
    # 正規表現の積で問う（Contains と Or をまとめて渡すと、z3 4.x の文字列の解き方では4分たっても終わらなかった）
    bad_res = [Concat(anyc, Re("/"), anyc), Re("."), Re(".."), Re("")]
    r = unsat
    for b in bad_res:
        so = Solver()
        so.set("timeout", 60000)
        so.add(InRe(s, Intersect(name_re, b)))
        rb = so.check()
        if rb != unsat:
            r = rb
    print(("証明  " if r == unsat else "反例  ") + "L2 valid_name に合う名前は / を含まず、空でも . でも .. でもない（z3）")
    # bash の [[ =~ ]] と z3 のモデルの突き合わせ（1文字は全部の1バイト、2文字は a〜z の後に全部の1バイト）
    cands = [chr(c) for c in range(1, 128)] + ["a" + chr(c) for c in range(1, 128)] + ["é", "aé", "ａ"]
    with tempfile.TemporaryDirectory() as d:
        inp = os.path.join(d, "in")
        with open(inp, "w", encoding="utf-8") as f:
            for c in cands:
                f.write(c.replace("\n", "\\n") + "\n")
        script = r'''while IFS= read -r l; do [[ "$l" == '\n' ]] && l=$'\n'; if [[ "$l" =~ ^[a-z][a-z0-9_-]*$ ]]; then echo 1; else echo 0; fi; done < "''' + inp + '"'
        out = subprocess.run(["bash", "-c", script], capture_output=True, text=True, env=dict(os.environ, HOME=d)).stdout.split()
    mism = []
    for c, o in zip(cands, out):
        so = Solver()
        so.add(InRe(StringVal(c), name_re))
        z = 1 if so.check() == sat else 0
        if z != int(o):
            mism.append((repr(c), o, z))
    print(("有界  " if not mism else "ずれ  ") + f"L2 bash の [[ =~ ]] と z3 のモデルが {len(cands)} 通りで一致" + (f": {mism[:5]}" if mism else "")
          + f"（LANG={os.environ.get('LANG', '')}）")
    return r == unsat and not mism


def l5():
    bases = ["fable", "claude-fable-5-2", "claude-fable-5-1", "fable-5-2", "my-fable-x"]
    cases = []
    for b in bases:
        for v in {b, b.upper(), b.capitalize()}:
            for suf in ["", "[1m]"]:
                cases.append(({}, v + suf))
    for alias in ["opus", "sonnet", "haiku", "OPUS", "Sonnet[1m]"]:
        env = "ANTHROPIC_DEFAULT_" + alias.lower().replace("[1m]", "").upper() + "_MODEL"
        for target in ["claude-fable-5-2", "Fable", "fable[1m]"]:
            cases.append(({env: target}, alias))
    with tempfile.TemporaryDirectory() as d:
        src = cam_src(d)
        bad = []
        for env, m in cases:
            e = dict(os.environ, HOME=d)
            for k in list(e):
                if k.startswith("ANTHROPIC_"):
                    del e[k]
            e.update(env)
            o = subprocess.run(["bash", "-c", f'set +eu; source "{src}"; watches_fable_v "$1"; echo "$WATCH"', "_", m],
                               capture_output=True, text=True, env=e, timeout=10).stdout.strip()
            if o != "1":
                bad.append((env, m, o))
    print(("有界  " if not bad else "反例  ") + f"L5 fable を含む名前と、Fable を指す別名 {len(cases)} 通りで watches_fable が 1" + (f": {bad}" if bad else ""))
    return not bad


if __name__ == "__main__":
    ok = l2()
    ok = l5() and ok
    sys.exit(0 if ok else 1)
