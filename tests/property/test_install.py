"""menubar/install.sh の完了メッセージの property test（P01）。

install.sh 本体は走らせない（swift build と launchctl を含むため）。CAM_TREE_UNDER_TEST（無ければこのリポジトリ）の
menubar/install.sh から、APP を含む最後の echo 行（完了メッセージ）だけを取り出し、
install.sh と同じ set -euo pipefail の /bin/bash で、APP を与えて走らせる。

直す前（258a0c4^）は "$APP（" の形で、UTF-8 のロケールの bash 3.2 は全角の「（」の1バイト目まで変数名に含め、
set -u で「APP?: unbound variable」になって止まった。C のロケールでは再現しない。
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest
from hypothesis import example, given, note
from hypothesis import strategies as st

from sandbox import ROOT, Sandbox

BASH = Path("/bin/bash")  # macOS の bash 3.2。install.sh の #!/bin/bash と同じもの
# before_after.py は、ログにこの語があれば「入口が無い」と数える。pytest は落ちた関数のソースもログに出すので、
# 語をソースにそのまま書くと、試験の失敗でも入口が無いと数えられる。実行時につなぐ
NO_ENTRANCE = "ENTRANCE" + "_MISSING"
TREE = Path(os.environ.get("CAM_TREE_UNDER_TEST") or ROOT)


def message_line() -> str:
    src = TREE / "menubar" / "install.sh"
    if not src.is_file():
        pytest.fail(f"{NO_ENTRANCE}: {src} が無い")
    lines = [l.strip() for l in src.read_text().splitlines() if l.strip().startswith("echo ") and "APP" in l]
    if not lines:
        pytest.fail(f"{NO_ENTRANCE}: {src} に APP を含む echo 行が無い")
    return lines[-1]


# NUL は引数に渡せない。サロゲートは UTF-8 にできない
paths = st.text(st.characters(codec="utf-8", exclude_characters="\x00"), min_size=1, max_size=40)
home_paths = st.builds(lambda home, rest: f"/Users/{home}/Applications/{rest}.app",
                       st.text("abcdefghijklmnopqrstuvwxyz", min_size=1, max_size=12), paths)


@given(st.one_of(home_paths, paths), st.sampled_from(["en_US.UTF-8", "ja_JP.UTF-8", "C"]))
@example("/Users/konaito/Applications/CamBar.app", "en_US.UTF-8")  # PR #9 で止まった形
def test_install_message_survives_set_u(app, locale):
    line = message_line()
    with Sandbox() as sb:
        script = sb.root / "message.sh"
        # APP は環境変数から受け取る。コマンドの文字に埋め込まない
        script.write_text(f'set -euo pipefail\nAPP="$CAM_APP"\n{line}\n')
        # 止まったときの bash は「APP\xef」のような UTF-8 として壊れたバイトを出す。sb.run は出力を UTF-8 で読むので
        # 読めずに落ちる。守り（sb.guard）は同じものを通してから、出力をバイトのまま受け取る
        env = sb.env({"CAM_APP": app, "LANG": locale, "LC_ALL": locale})
        sb.guard(env)
        p = subprocess.run([str(BASH), str(script)], env=env, cwd=str(sb.home), input=b"", capture_output=True,
                           timeout=60)
        err = p.stderr.decode("utf-8", "replace").strip()
        note(f"line={line!r}\nrc={p.returncode}\nstdout={p.stdout!r}\nstderr={p.stderr!r}")
        assert p.returncode == 0, f"PROPERTY_FAILED: 完了メッセージが set -u で止まった（{err}）"
        assert b"unbound variable" not in p.stderr, f"PROPERTY_FAILED: {err}"
        assert app.encode() in p.stdout, f"PROPERTY_FAILED: APP のパスがそのまま出ていない: {p.stdout!r}"
