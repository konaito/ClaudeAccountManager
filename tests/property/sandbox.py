"""cam を一時 HOME と偽のコマンドで走らせる道具（issue #48 の property test 用）。

本物の設定・Keychain・API・claude には触らない。
- HOME は一時ディレクトリにする。
- PATH は「偽物のディレクトリ、/usr/bin、/bin、/usr/sbin、/sbin」だけにする。~/.local/bin や Homebrew の
  claude は見えない。security、curl、claude、launchctl は必ず偽物を置く。
- 走らせる前に、HOME が一時ディレクトリの下にあり、上の4つが偽物を指すことを確かめる。違えば SandboxAbort を投げて中断する。

試験する cam は環境変数 CAM_UNDER_TEST で替えられる（直す前の版を試すため。before_after.py が使う）。
無ければこのリポジトリの cam を使う。
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FAKE_MARK = "# cam-property-fake"
GUARDED = ("security", "curl", "claude", "launchctl")


class SandboxAbort(RuntimeError):
    """偽物の確かめに失敗した。試験を落とすのではなく中断する。"""


def cam_under_test() -> Path:
    p = Path(os.environ.get("CAM_UNDER_TEST") or ROOT / "cam")
    if not p.is_file():
        raise SandboxAbort(f"試験する cam が無い: {p}")
    return p


# 偽の security。$SB/keychain.json の項目 [{svc, acct, data}] を、本物と同じく
# find-generic-password -s <svc> [-a <acct>] -w で引く。-a が無ければ並びの先頭の項目を返す。
FAKE_SECURITY = r'''#!/bin/bash
# cam-property-fake
echo "$*" >>"$SB/security.log"
[[ "$1" == find-generic-password ]] || { echo "偽の security: $1 は扱わない" >&2; exit 2; }
shift
svc="" acct="" w=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        -s) svc="$2"; shift 2 ;;
        -a) acct="$2"; shift 2 ;;
        -w) w=1; shift ;;
        *) shift ;;
    esac
done
[[ -f "$SB/keychain.json" ]] || exit 44
out=$(/usr/bin/jq -r --arg s "$svc" --arg a "$acct" \
    'first(.[] | select(.svc == $s and ($a == "" or .acct == $a))) | .data' "$SB/keychain.json")
[[ -n "$out" && "$out" != null ]] || exit 44
echo "$out"
'''

# 偽の curl。Authorization: Bearer <トークン> を読み、$SB/api/<トークン>.json の {code, body} を返す。
# 呼ばれたトークンを $SB/curl.log に1行ずつ残す。-f と -w '%{http_code}' を本物と同じように扱う。
FAKE_CURL = r'''#!/bin/bash
# cam-property-fake
tok="" fail=0 wfmt=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -H) [[ "$2" == "Authorization: Bearer "* ]] && tok="${2#Authorization: Bearer }"; shift 2 ;;
        -w) wfmt="$2"; shift 2 ;;
        -m) shift 2 ;;
        -sf|-fs) fail=1; shift ;;
        -f) fail=1; shift ;;
        *) shift ;;
    esac
done
echo "$tok" >>"$SB/curl.log"
f="$SB/api/$tok.json"
if [[ ! -f "$f" ]]; then code=401; body='{"error":"unknown token"}'
else code=$(/usr/bin/jq -r .code "$f"); body=$(/usr/bin/jq -c .body "$f"); fi
if [[ $fail == 1 && $code -ge 400 ]]; then exit 22; fi
printf '%s' "$body"
if [[ -n "$wfmt" ]]; then
    w=${wfmt//%\{http_code\}/$code}
    printf "${w//%/%%}"
fi
exit 0
'''

# 偽の claude。本物の claude -p と同じく標準入力を読み切る。呼ばれたことを $SB/claude.log に
# 「CLAUDE_CONFIG_DIR の最後の名前 引数」で1行残す。$SB/claude-hook があれば source する（試験ごとの動き）。
FAKE_CLAUDE = r'''#!/bin/bash
# cam-property-fake
[[ -t 0 ]] || cat >/dev/null
name=${CLAUDE_CONFIG_DIR:-}; name=${name##*/}
echo "${name:--} $*" >>"$SB/claude.log"
[[ -f "$SB/claude-hook" ]] && source "$SB/claude-hook"
echo '{"type":"result","subtype":"success","num_turns":0}'
exit 0
'''

FAKE_LAUNCHCTL = r'''#!/bin/bash
# cam-property-fake
echo "偽の launchctl: 試験からは呼ばない（$*）" >&2
echo "$*" >>"$SB/launchctl.log"
exit 3
'''


@dataclass
class Sandbox:
    """1つの例ごとに作り直す一時 HOME。with で使う。"""

    cam: Path = field(default_factory=cam_under_test)
    root: Path = field(init=False)
    home: Path = field(init=False)
    fakebin: Path = field(init=False)

    def __enter__(self) -> "Sandbox":
        self.root = Path(tempfile.mkdtemp(prefix="camprop.")).resolve()
        self.home = self.root / "home"
        self.fakebin = self.root / "fakebin"
        for d in (self.home, self.fakebin, self.root / "api", self.root / "tmp"):
            d.mkdir(parents=True)
        self.write_fake("security", FAKE_SECURITY)
        self.write_fake("curl", FAKE_CURL)
        self.write_fake("claude", FAKE_CLAUDE)
        self.write_fake("launchctl", FAKE_LAUNCHCTL)
        return self

    def __exit__(self, *exc) -> None:
        shutil.rmtree(self.root, ignore_errors=True)

    # ---- 偽物 ----
    def write_fake(self, name: str, text: str) -> Path:
        assert FAKE_MARK in text, "偽物には目印を入れる"
        p = self.fakebin / name
        p.write_text(text)
        p.chmod(0o755)
        return p

    def remove_fake(self, name: str) -> None:
        """偽物を消す（そのコマンドが PATH に無い状態を作る）。security などの守りの対象は消せない。"""
        (self.fakebin / name).unlink()

    def env(self, extra: dict[str, str] | None = None) -> dict[str, str]:
        e = {
            "HOME": str(self.home),
            "USER": os.environ.get("USER", "tester"),
            "PATH": f"{self.fakebin}:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "TMPDIR": str(self.root / "tmp") + "/",
            "SB": str(self.root),
            "TZ": os.environ.get("TZ", "Asia/Tokyo"),
            # 本物の /Library/Application Support/ClaudeCode/managed-settings.json を読ませない（#43 以降の cam）
            "CAM_TEST_MANAGED_SETTINGS": str(self.root / "managed-settings.json"),
        }
        if extra:
            e.update(extra)
        return e

    def guard(self, env: dict[str, str], allow_missing: tuple[str, ...] = ()) -> None:
        home = Path(env["HOME"]).resolve()
        if self.root not in home.parents:
            raise SandboxAbort(f"HOME が一時ディレクトリの下に無い: {home}")
        for name in GUARDED:
            found = shutil.which(name, path=env["PATH"])
            if found is None and name in allow_missing:
                continue
            if found is None or Path(found).parent != self.fakebin:
                raise SandboxAbort(f"{name} が偽物を指していない: {found}")
            if FAKE_MARK not in Path(found).read_text():
                raise SandboxAbort(f"{name} に偽物の目印が無い: {found}")

    def run(self, *args: str, env: dict[str, str] | None = None, cwd: Path | None = None,
            input: str | None = None, timeout: float = 60, allow_missing: tuple[str, ...] = (),
            program: Path | None = None) -> subprocess.CompletedProcess:
        """cam（または program）を走らせる。走らせる前に守りを確かめる。"""
        e = self.env(env)
        self.guard(e, allow_missing)
        cmd = [str(program or self.cam), *args]
        return subprocess.run(cmd, env=e, cwd=str(cwd or self.home), input=input if input is not None else "",
                              capture_output=True, text=True, errors="replace", timeout=timeout)

    # ---- よく使う置き方 ----
    @property
    def cam_home(self) -> Path:
        return self.home / ".cam"

    def add_commands(self, names: list[str], default: str | None = None, mark: str = FAKE_MARK) -> None:
        """~/.cam/bin に、呼ばれたら「launched 名前 引数」を出すだけの偽の起動用コマンドを置く。
        default 以外はプロファイルのディレクトリも作る。"""
        b = self.cam_home / "bin"
        b.mkdir(parents=True, exist_ok=True)
        (self.cam_home / "profiles").mkdir(parents=True, exist_ok=True)
        for n in names:
            p = b / n
            p.write_text(f'#!/bin/sh\n{mark}\necho "launched {n} $*"\n')
            p.chmod(0o755)
            if n != default:
                (self.cam_home / "profiles" / n).mkdir(parents=True, exist_ok=True)

    def keychain_items(self, items: list[dict]) -> None:
        """偽の security が引く項目を置く。items は [{svc, acct, data(dict か str)}]"""
        out = []
        for it in items:
            d = it["data"]
            out.append({"svc": it["svc"], "acct": it["acct"], "data": d if isinstance(d, str) else json.dumps(d)})
        (self.root / "keychain.json").write_text(json.dumps(out))

    def api_response(self, token: str, code: int, body: dict | str) -> None:
        (self.root / "api" / f"{token}.json").write_text(json.dumps({"code": code, "body": body}))

    def log_lines(self, name: str) -> list[str]:
        p = self.root / f"{name}.log"
        return p.read_text().splitlines() if p.exists() else []

    def keychain_service(self, name: str) -> str:
        """cam が引く項目名。プロファイルがあれば sha256(プロファイルのパス) の先頭8桁を付ける。"""
        import hashlib
        prof = self.cam_home / "profiles" / name
        svc = "Claude Code-credentials"
        if prof.is_dir():
            svc += "-" + hashlib.sha256(str(prof).encode()).hexdigest()[:8]
        return svc
