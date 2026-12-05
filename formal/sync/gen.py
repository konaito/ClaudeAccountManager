"""cam sync の有界検査のケースを、軸ごとに全部の組み合わせで JSON の行として出す。

使い方: uv run python formal/sync/gen.py [生成の名前...] > cases.jsonl
ファイルの鍵: master（~/.claude.json）、p1（起動するプロファイル）、p2（もう1つのプロファイル）。
値が None のファイルは置かない（p1 なら初めての起動、p2 ならログインしていない）。
"""
import itertools
import json
import sys

V = {"v1": {"type": "http", "url": "https://v1"}, "v2": {"type": "http", "url": "https://v2"}}
KEYS = ["master", "p1", "p2"]
NOFILE = "nofile"


def base(key):
    # 管理しない値（S9 で変わらないことを見る）。projects の中の管理しない値も置く
    return {
        "numStartups": len(key),
        "oauthAccount": {"emailAddress": f"{key}@example.com"},
        "projects": {"/w/z": {"allowedTools": ["Bash"], "lastCost": 1}},
    }


def case(gen, idx, files, mcp_ledger=None, share_ledger=None, mtimes=None, extra=None):
    c = {
        "id": f"{gen}-{idx:05d}",
        "gen": gen,
        "self": "p1",
        "files": files,
        "mcp_ledger": mcp_ledger,
        "share_ledger": share_ledger,
        "mtimes": mtimes or {"master": 1, "p1": 2, "p2": 3},
    }
    if extra:
        c.update(extra)
    return c


def gen_mcp():
    # 各ファイル: 無い、または a∈{無し,v1,v2} × b∈{無し,v1}。台帳: 無い、[]、[a]、[b]、[a,b]
    states = [NOFILE] + [(a, b) for a in (None, "v1", "v2") for b in (None, "v1")]
    ledgers = [None, [], ["a"], ["b"], ["a", "b"]]
    i = 0
    for sm, s1, s2, led in itertools.product(states, states, states, ledgers):
        files = {}
        for k, s in zip(KEYS, (sm, s1, s2)):
            if s == NOFILE:
                files[k] = None
                continue
            o = base(k)
            m = {}
            if s[0]:
                m["a"] = V[s[0]]
            if s[1]:
                m["b"] = V[s[1]]
            o["mcpServers"] = m
            files[k] = o
        yield case("mcp", i, files, mcp_ledger=led)
        i += 1


def gen_trust():
    # 各ファイルの /w/x: エントリ無し、hasTrustDialogAccepted が false（ほかの値あり）、true。/w/y: 無し、true
    xs = [None, False, True]
    ys = [None, True]
    per = list(itertools.product(xs, ys))
    i = 0
    for pm, p1, p2 in itertools.product(per + [NOFILE], per + [NOFILE], per + [NOFILE]):
        if pm == NOFILE:
            continue  # 大元の無い状態は mcp の生成で見る
        files = {}
        for k, s in zip(KEYS, (pm, p1, p2)):
            if s == NOFILE:
                files[k] = None
                continue
            o = base(k)
            o["mcpServers"] = {}
            x, y = s
            if x is not None:
                o["projects"]["/w/x"] = {"hasTrustDialogAccepted": x, "history": [k]}
            if y is not None:
                o["projects"]["/w/y"] = {"hasTrustDialogAccepted": y}
            files[k] = o
        yield case("trust", i, files, mcp_ledger=[])
        i += 1


# 共通の項目の生成。値の取り方を項目ごとに渡す
ABSENT = "absent"


def share_gen(gen, vals_master, vals_prof, put, ledgers, value_of, union=False):
    """vals_*: その項目の状態の一覧。put(obj, state) で obj に置く。value_of(state) は正規化した値（cam と独立に書いた期待値の材料）。
    ledgers: (名前, 控え) の一覧。控えの files は鍵の並び。"""
    i = 0
    for sm, s1, s2 in itertools.product(vals_master, vals_prof, vals_prof):
        for lname, led in ledgers:
            files = {}
            for k, s in zip(KEYS, (sm, s1, s2)):
                if s == NOFILE:
                    files[k] = None
                    continue
                o = base(k)
                o["mcpServers"] = {}
                put(o, s)
                files[k] = o
            # 2つ以上のファイルが控えと違う値に変わっていれば、変更時刻の順を2通り試す
            orders = [{"master": 1, "p1": 2, "p2": 3}]
            if True:  # 控えが読めない（garbage）ときは、控えが無いときと同じに扱われる
                basev = None
                known = [k for k in KEYS if files[k] is not None]
                if isinstance(led, dict):
                    basev = led.get("_base")
                    known = [k for k in led["files"] if files.get(k) is not None]
                changed = {json.dumps(value_of(s), sort_keys=True)
                           for k, s in zip(KEYS, (sm, s1, s2))
                           if k in known and value_of(s) != basev}
                if len(changed) > 1:
                    orders.append({"master": 3, "p1": 2, "p2": 1})
                    orders.append({"master": 2, "p1": 3, "p2": 1})
            for mt in orders:
                led_out = led
                if isinstance(led, dict):
                    led_out = {k: v for k, v in led.items() if k != "_base"}
                yield case(gen, i, files, mcp_ledger=[], share_ledger=led_out, mtimes=mt, extra={"ledger_name": lname, "multi": len(orders) > 1})
                i += 1


def gen_top():
    vals = [ABSENT, "null", "t1", "t2"]

    def put(o, s):
        if s == "null":
            o["theme"] = None
        elif s != ABSENT:
            o["theme"] = s

    def value_of(s):
        return s if s in ("t1", "t2") else None

    ledgers = [
        ("none", None),
        ("all-empty", {"files": KEYS, "top": {}, "lm": {}, "gh": {}, "_base": None}),
        ("all-t1", {"files": KEYS, "top": {"theme": "t1"}, "lm": {}, "gh": {}, "_base": "t1"}),
        ("mp1-t1", {"files": ["master", "p1"], "top": {"theme": "t1"}, "lm": {}, "gh": {}, "_base": "t1"}),
        ("garbage", "not json"),
    ]
    yield from share_gen("top", vals, [NOFILE] + vals, put, ledgers, value_of)


def gen_lm():
    vals = [ABSENT, "entry", "empty", "v1", "v2"]

    def put(o, s):
        if s == "entry":
            o["projects"]["/w/x"] = {"history": ["h"]}
        elif s == "empty":
            o["projects"]["/w/x"] = {"mcpServers": {}}
        elif s in ("v1", "v2"):
            o["projects"]["/w/x"] = {"mcpServers": {"a": V[s]}}

    def value_of(s):
        return {"a": V[s]} if s in ("v1", "v2") else None

    ledgers = [
        ("none", None),
        ("all-empty", {"files": KEYS, "top": {}, "lm": {}, "gh": {}, "_base": None}),
        ("all-v1", {"files": KEYS, "top": {}, "lm": {"/w/x": {"a": V["v1"]}}, "gh": {}, "_base": {"a": V["v1"]}}),
    ]
    yield from share_gen("lm", vals, vals, put, ledgers, value_of)


def gen_gh():
    vals = [ABSENT, "nonobj", "rnull", "one", "two"]

    def put(o, s):
        if s == "nonobj":
            o["githubRepoPaths"] = []
        elif s == "rnull":
            o["githubRepoPaths"] = {"r": None}
        elif s == "one":
            o["githubRepoPaths"] = {"r": ["/p1"]}
        elif s == "two":
            o["githubRepoPaths"] = {"r": ["/p2", "/p1"]}

    def value_of(s):
        return {"one": ["/p1"], "two": ["/p2", "/p1"]}.get(s)

    ledgers = [
        ("none", None),
        ("all-empty", {"files": KEYS, "top": {}, "lm": {}, "gh": {}, "_base": None}),
        ("all-one", {"files": KEYS, "top": {}, "lm": {}, "gh": {"r": ["/p1"]}, "_base": ["/p1"]}),
    ]
    yield from share_gen("gh", vals, vals, put, ledgers, value_of)


def gen_ext():
    vals = [ABSENT, "false", "true"]

    def put(o, s):
        if s != ABSENT:
            o["projects"]["/w/x"] = {"hasClaudeMdExternalIncludesApproved": s == "true"}

    def value_of(s):
        return s == "true"

    ledgers = [("none", None), ("all-empty", {"files": KEYS, "top": {}, "lm": {}, "gh": {}, "_base": None})]
    yield from share_gen("ext", vals, [NOFILE] + vals, put, ledgers, value_of)


def gen_model():
    # settings.json の model の網羅（S16）。.claude.json は全部同じにして、共通の値の書き込みを起こさない
    settings = ["absent", "notjson", "nomodel", "null", "empty", "m-def", "m-old", "m-user"]
    pins = [None, "m-def", "m-old"]
    catalogs = [None, "m-def", "m-new"]
    forms = ["file", "link"]
    i = 0
    for st, pin, cat, form in itertools.product(settings, pins, catalogs, forms):
        if st in ("absent",) and form == "link":
            continue
        files = {k: dict(base(k), mcpServers={}) for k in KEYS}
        ledger = {"files": KEYS, "top": {}, "lm": {}, "gh": {}}
        yield case("model", i, files, mcp_ledger=[], share_ledger=ledger,
                   extra={"settings": st, "pin": pin, "catalog": cat, "settings_form": form})
        i += 1


GENS = {"mcp": gen_mcp, "trust": gen_trust, "top": gen_top, "lm": gen_lm, "gh": gen_gh, "ext": gen_ext, "model": gen_model}

if __name__ == "__main__":
    names = sys.argv[1:] or list(GENS)
    for n in names:
        for c in GENS[n]():
            print(json.dumps(c, ensure_ascii=False, sort_keys=True))
