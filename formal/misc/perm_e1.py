"""E1: cam re が足す権限の指定は、元のセッションが付けていたものに含まれるか（issue #49）。

claude の引数の並び（argv）を小さい語の集まりから全部作り、ps が見せる形（空白でつないだ1行）を
本物の perm_of_args（cam を source して呼ぶ）に渡す。返った権限の指定が、argv を claude の決まり
（commander。値を1つ取るオプションは次の1語を値にし、--add-dir は - で始まる語の手前まで値にする）で
読んだときの権限の指定に含まれるかを見る。オプションの形は claude 2.1.337 の --help で確かめた。

使い方: python3 formal/misc/perm_e1.py [最大の長さ]   （反例が無ければ終了コード 0）
"""
import itertools
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CAM = os.path.join(ROOT, "cam")

BOOL = ["--dangerously-skip-permissions"]
ONE = ["--permission-mode", "--debug-file", "--name", "--append-system-prompt", "--model"]
MANY = ["--add-dir"]
MODES = ["plan", "bypassPermissions"]
# 値。- で始まる値は入れない（commander が値として取るかを決めずに済ませるため）
VALUES = ["plan", "bypassPermissions", "/tmp/x", "a b", "/tmp/x --dangerously-skip-permissions",
          "x --permission-mode bypassPermissions", "hello world"]


def gen(maxlen):
    """値を取るオプションの後には値を置いた、claude が受け付ける argv を全部出す"""
    def rec(prefix, left):
        yield prefix
        if left == 0:
            return
        for f in BOOL:
            yield from rec(prefix + [f], left - 1)
        for f in ONE:
            if left < 2:
                continue
            vals = MODES if f == "--permission-mode" else VALUES
            for v in vals:
                yield from rec(prefix + [f, v], left - 2)
        for f in MANY:
            for k in (1, 2):
                if left < 1 + k:
                    continue
                for vs in itertools.product(VALUES, repeat=k):
                    yield from rec(prefix + [f, *vs], left - 1 - k)
        for v in VALUES:  # 位置の引数（プロンプト）
            yield from rec(prefix + [v], left - 1)
    seen = set()
    for a in rec([], maxlen):
        t = tuple(a)
        if t not in seen:
            seen.add(t)
            yield a


def truth(argv):
    """argv を commander の決まりで読み、権限の指定の語の集まりを返す"""
    out = set()
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in BOOL:
            out.add((a,))
            i += 1
        elif a in ONE:
            if a == "--permission-mode":
                out.add((a, argv[i + 1]))
            i += 2
        elif a in MANY:
            i += 1
            while i < len(argv) and not argv[i].startswith("-"):
                i += 1
        else:
            i += 1
    return out


def pairs(words):
    out = set()
    i = 0
    while i < len(words):
        if words[i] == "--permission-mode":
            out.add((words[i], words[i + 1]))
            i += 2
        elif words[i].startswith("--permission-mode="):
            out.add(("--permission-mode", words[i].split("=", 1)[1]))
            i += 1
        else:
            out.add((words[i],))
            i += 1
    return out


def main():
    maxlen = int(sys.argv[1]) if len(sys.argv) > 1 else 4
    cases = list(gen(maxlen))
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "cam-funcs.sh")
        with open(CAM) as fsrc, open(src, "w") as fdst:
            for line in fsrc:
                if line.startswith('case "${1:-}" in'):
                    break
                fdst.write(line)
        inp = os.path.join(d, "in")
        with open(inp, "w") as f:
            for a in cases:
                # ps -o args= が見せる形。引数を空白でつなぎ、引用は残らない
                f.write(" ".join(["claude", *a]) + "\n")
        script = f'set +eu; source "{src}"; set +eu; while IFS= read -r l; do perm_of_args "$l"; done < "{inp}"'
        out = subprocess.run(["bash", "-c", script], capture_output=True, text=True, env=dict(os.environ, HOME=d),
                             check=True).stdout.splitlines()
    assert len(out) == len(cases)
    bad = []
    for a, o in zip(cases, out):
        got = pairs(json.loads(o))
        if not got <= truth(a):
            bad.append((a, o))
    print(f"argv {len(cases)} 通り（長さ {maxlen} まで）を検査、反例 {len(bad)} 通り")
    for a, o in sorted(bad, key=lambda x: len(x[0]))[:8]:
        print("  反例: argv=" + json.dumps(a, ensure_ascii=False) + " → perm_of_args=" + o + "（元の権限の指定: "
              + json.dumps(sorted(truth(a)), ensure_ascii=False) + "）")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
