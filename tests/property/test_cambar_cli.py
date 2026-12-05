"""P23（db7ce8b、#32）: CamBar --poll（試験用の入口）が CAM_TEST_KEYCHAIN 無しでも走り、本物の Keychain を読んで
本物の更新を走らせうる状態だった。

性質: CAM_BIN か CAM_TEST_KEYCHAIN のどちらかが無ければ、CamBar --poll は cam を呼ばずに終了コード 2 で終わる。
対照として、両方あって --display が正しければ、偽の cam が呼ばれることも確かめる（記録の仕組みが動いている確かめ）。

試験する CamBar は CAM_TREE_UNDER_TEST（無ければこのリポジトリ）の menubar を、一時ディレクトリに写して組んだもの。
menubar/.build には書かない。

本物に触らないための守り:
- HOME と CFFIXED_USER_HOME を一時ディレクトリにする。CamBar は CAM_BIN が無いと NSHomeDirectory()/.cam/bin/cam を
  呼ぶ。NSHomeDirectory() は環境変数 HOME に従わず、CFFIXED_USER_HOME に従う（2026-12-05 に swift で確かめた）。
  組んだ後に、同じ環境で NSHomeDirectory() が一時ディレクトリを返すことを確かめ、違えば中断する。
- CAM_BIN の偽物と同じものを <一時 HOME>/.cam/bin/cam にも置く。どちらが呼ばれても記録に残り、本物の cam は呼ばれない。
- CAM_BIN が無い組を走らせる前に、試すツリーの pollPreview が CAM_BIN の有無を確かめていることをソースで見る。
  無ければ（CAM_BIN の確かめより前の版）中断する。
- security・curl・claude・launchctl は sandbox.py の偽物にする（偽の cam は何も呼ばないが、念のため）。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

import pytest
from hypothesis import given, settings
from hypothesis import strategies as st

from sandbox import FAKE_MARK, ROOT, Sandbox, SandboxAbort

TREE = Path(os.environ.get("CAM_TREE_UNDER_TEST") or ROOT)

# 偽の cam。呼ばれたら引数を $SB/cam.log に1行残し、cam usage --json の形の JSON を1件出す
FAKE_CAM = r'''#!/bin/bash
# cam-property-fake
echo "$0 $*" >>"$SB/cam.log"
printf '{"best":null,"choice":"unknown","fetched_at":%s,"accounts":[]}\n' "$(/bin/date +%s)"
'''


@pytest.fixture(scope="module")
def cambar() -> Path:
    src = TREE / "menubar"
    sources = "\n".join(p.read_text() for p in sorted((src / "Sources/CamBar").glob("*.swift")))
    if '"--poll"' not in sources:
        # --poll の入口が無い版。走らせるとメニューバーのアプリとして起動するので、走らせない
        pytest.exit(f"ENTRANCE_MISSING: {src} の CamBar に --poll が無い", returncode=3)
    if not re.search(r'\["CAM_BIN"\]\s*!=\s*nil', sources):
        raise SandboxAbort(f"{src} の --poll は CAM_BIN の有無を確かめていない。CAM_BIN 無しの組を走らせると本物の cam を呼びうる")
    work = Path(tempfile.mkdtemp(prefix="cam48-cambar-cli.")).resolve()
    try:
        shutil.copytree(src, work / "menubar", ignore=shutil.ignore_patterns(".build", ".swiftpm"))
        scratch = work / "build"
        p = subprocess.run(["swift", "build", "-q", "--package-path", str(work / "menubar"), "--scratch-path", str(scratch)],
                           capture_output=True, text=True, timeout=1800)
        if p.returncode != 0:
            pytest.exit(f"BUILD_FAILED: CamBar を組めなかった\n{p.stdout[-3000:]}\n{p.stderr[-3000:]}", returncode=2)
        bindir = subprocess.run(["swift", "build", "--package-path", str(work / "menubar"), "--scratch-path", str(scratch),
                                 "--show-bin-path"], capture_output=True, text=True, check=True).stdout.strip()
        binary = Path(bindir) / "CamBar"
        if not binary.is_file():
            pytest.exit(f"BUILD_FAILED: CamBar が無い: {binary}", returncode=2)
        check_fixed_home(work)
        yield binary
    finally:
        shutil.rmtree(work, ignore_errors=True)


def check_fixed_home(work: Path) -> None:
    """一時 HOME と CFFIXED_USER_HOME の下で、Foundation の NSHomeDirectory() が一時ディレクトリを返すか確かめる。"""
    script = work / "home.swift"
    script.write_text("import Foundation\nprint(NSHomeDirectory())\n")
    with Sandbox() as sb:
        env = sb.env({"CFFIXED_USER_HOME": str(sb.home)})
        env["PATH"] = os.environ.get("PATH", "/usr/bin:/bin")
        p = subprocess.run(["swift", str(script)], env=env, capture_output=True, text=True, timeout=300)
        got = p.stdout.strip()
        if p.returncode != 0 or Path(got).resolve() != sb.home:
            raise SandboxAbort(f"CFFIXED_USER_HOME で NSHomeDirectory() が一時 HOME にならない: {got!r} {p.stderr[-500:]}")


def install_fake_cam(sb: Sandbox) -> Path:
    fake = sb.root / "fakecam" / "cam"
    fake.parent.mkdir()
    fake.write_text(FAKE_CAM)
    fake.chmod(0o755)
    # CAM_BIN が無いときに CamBar が呼ぶ場所にも、同じ偽物を置く
    home_cam = sb.home / ".cam" / "bin" / "cam"
    home_cam.parent.mkdir(parents=True)
    shutil.copy(fake, home_cam)
    home_cam.chmod(0o755)
    # 目印の確かめはここでする。試験の関数の中に中断の例外名を書くと、反例の traceback に出て、
    # before_after.py の classify() が aborted と数えるため
    if FAKE_MARK not in fake.read_text() or FAKE_MARK not in home_cam.read_text():
        raise SandboxAbort(f"偽の cam に目印が無い: {fake}")
    return fake


env_case = st.fixed_dictionaries({
    "cam_bin": st.booleans(),
    "keychain": st.sampled_from(["absent", "dir", "missing-path"]),
    "display": st.sampled_from(["on", "off", "asleep", "bogus"]),
    "api": st.booleans(),
    "ps": st.booleans(),
})


@settings(max_examples=40)
@given(case=env_case)
def test_poll_refuses_without_test_keychain(cambar: Path, case: dict) -> None:
    with Sandbox() as sb:
        fake = install_fake_cam(sb)
        extra = {"CFFIXED_USER_HOME": str(sb.home)}
        if case["cam_bin"]:
            extra["CAM_BIN"] = str(fake)
        if case["keychain"] == "dir":
            (sb.root / "keychain").mkdir()
            extra["CAM_TEST_KEYCHAIN"] = str(sb.root / "keychain")
        elif case["keychain"] == "missing-path":
            extra["CAM_TEST_KEYCHAIN"] = str(sb.root / "no-such-keychain")
        if case["api"]:
            extra["CAM_TEST_API"] = str(sb.root / "api")
        if case["ps"]:
            (sb.root / "ps").write_text("")
            extra["CAM_TEST_PS"] = str(sb.root / "ps")
        # Sandbox.run は親の環境を引き継がず、Sandbox.env が作る環境だけで走らせる（親の CAM_BIN などは混ざらない）
        p = sb.run("--poll", "--display", case["display"], env=extra, program=cambar, timeout=60)
        calls = sb.log_lines("cam")
        missing = not case["cam_bin"] or case["keychain"] == "absent"
        if missing:
            assert calls == [], f"CAM_BIN か CAM_TEST_KEYCHAIN が無いのに cam が呼ばれた: {calls}（{case}、stderr={p.stderr!r}）"
            assert p.returncode == 2, f"終了コードが {p.returncode}（{case}、stderr={p.stderr!r}）"
        elif case["display"] != "bogus":
            # 対照: 両方あれば偽の cam が CAM_BIN の場所で呼ばれる。CamBar は /private/var を /var に縮めて起動するので、
            # 記録のパスは実体で比べる
            called = calls[0].split(" usage --json")[0] if calls and " usage --json" in calls[0] else None
            assert called is not None and Path(called).resolve() == fake.resolve(), \
                f"両方あるのに偽の cam が CAM_BIN の場所で呼ばれない: {calls}（{case}）"
            assert p.returncode == 0, f"終了コードが {p.returncode}（{case}、stderr={p.stderr!r}）"
