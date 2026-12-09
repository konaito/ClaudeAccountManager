# formal/tla の結果（issue #49、S10 S11 S12 R4（並行） B1 B2 B3）

## #77・#76 の後（Lock.tla の書き直し）

Lock.tla を、#72 のロック（mkdir、pid の書き込み、kill -0 での生死の確認、`.sync.break`）と #77 の PR の直しを写すモデルに書き直した（#76）。定数 Rename で解放を選ぶ。FALSE は #72（7381f8d）の「rm -f pid → rmdir」、TRUE は #77 で直した「pid を入れたまま mv "$lock" "$lock.rel.$$" → 変えた先を rm -rf」。定数 PidReread で sync_lock_stale を選ぶ。FALSE は #72 の「pid を読み、kill -0 が通らなければ古い」、TRUE は「kill -0 が通らなければ pid を読み直し、同じ pid のときだけ古い」。pid の読み取りと kill -0 は別の歩みにした（読んだ pid は seen に覚える）。
時間の経過は、ロックと `.sync.break` の mtime が1分を超える歩みで、いつでも起きる（cam がどこで止まってもよい）。前提を2つ、定数で選べるようにした。PidWithin1Min は「生きている cam は mkdir から1分以内に pid を書く」、BreakWithin1Min は「生きている cam は `.sync.break` を1分以内に手放す」。どちらも cam のコメントにある決まり（pid の無いロックと `.sync.break` を1分で古いとみなす）の前提で、外すと反例が出る。
pid を消すとロックの mtime は新しくなる（2026-12-05 に APFS で確かめた）。モデルもそう写した。だから #77 の穴が開くのは、A が rm と rmdir の間で1分を超えて止まったときだけになる。

TLC の結果（`formal/tla/run.sh`、出力は artifacts/issue-49/tla/tlc/Lock_*.out。どれも mkdir の試行 MaxTries=2）:

| 設定 | 解放 | 範囲 | 結果 |
|---|---|---|---|
| Lock_v72_mutex | #72（Rename、PidReread とも FALSE） | cam 3つ、止まらない、残りなし、前提2つあり | Mutex が破れる（終了コード 12）。A が pid を消した後、rmdir の前で1分を超え、C が古いロックとして消して取り、A の rmdir が C の空のロックを消す（#77） |
| Lock_v72_work | #72 | 同上 | WorkMutex が破れる。同じ穴で、2つの cam が got=1 のまま同時に同期する |
| Lock_rename_only_mutex | 解放だけ直す（Rename=TRUE、PidReread=FALSE） | cam 3つ、止まらない、残りなし、前提2つあり | Mutex が破れる。C が消す役の中で A の pid を読んだ後、A が mv で手放して終わり、B が mkdir する。C の kill -0 は A が終わったので通らず、C は B のロックを消す。#72 の cam にもある並びで、#77 の PR で pid の読み直しを足して直した |
| Lock_fix_mutex | 直した後（Rename、PidReread とも TRUE。以下同じ） | cam 3つ、どの行でも止まる（消す役の中も）、前の cam の残り（ロックの pid あり・なし、古い・新しい、`.sync.break`）から始める、前提2つあり | 通る。449,005 状態。Mutex と WorkMutex |
| Lock_fix_live | 直した後 | 同上、cam の歩みに弱い公平性 | 通る。449,005 状態。SyncEnds（止まらなかった cam はいつか終わる。S11） |
| Lock_fix_4cams_nobrkcrash | 直した後 | cam 4つ、どの行でも止まる（消す役の中は除く）、残りから始める（`.sync.break` の残りは除く）、前提2つあり | 通る。27,490,544 状態（6 workers で約4分）。Mutex と WorkMutex |
| Lock_fix_4cams | 直した後 | cam 4つ、消す役の中でも止まる、`.sync.break` の残りも含む | Mutex が破れる（#79）。古い `.sync.break` を2つの cam が古いと見て、後の rmdir が別の cam の新しい `.sync.break` を消し、消す役が2つになる |
| Lock_fix_nopid | 直した後 | Lock_fix_mutex から前提 PidWithin1Min を外す | Mutex が破れる。mkdir と pid の書き込みの間で1分を超えると、ほかの cam が消して取る |
| Lock_fix_nobreak | 直した後 | Lock_fix_mutex から前提 BreakWithin1Min を外す | Mutex が破れる。消す役の中で pid を読んで（まだ無い）から find までに1分を超えると、その間に pid を書いて同期している cam のロックを、古い pid なしのロックとして消す |

cam 5つ以上と MaxTries=3 以上は調べていない。

本物の cam での再現（各10回、artifacts/issue-77/repro10/）:

`formal/tla/gate/repeat.sh 10 <証拠> <スクリプト...>` で流した。打ち切り（待ちが8秒で打ち切られた回）は3つの版の全部の回で0。

| 再現 | #72 より前（8c1b562） | #72（7381f8d） | #77 で直した cam |
|---|---|---|---|
| S10-release-window-double-holder（#77、新規） | 1 が10回 | 1 が10回 | 0 が10回 |
| S10-holdover-double-holder | 1 が10回 | 0 が10回 | 0 が10回 |
| S10-stale-lock-double-holder | 1 が10回 | 0 が10回 | 0 が10回 |
| S11-stale-lock-race | 1 が10回 | 0 が10回 | 0 が10回 |

S10-holdover は、以前は 7381f8d の cam で10回中9回が 1 だった（#77）。A が pid を消した後で touch していたためで、今はそれを S10-release-window が受け持つ。

再現の判定（formal/tla/gate/holders.sh）は、ロックの名前を手放す歩みを rmdir "$lock" だけでなく mv "$lock" でも数えるように変えた。直した cam は mv で名前を手放し、その後の rm -rf は変えた先の名前に対して行うため。直す前の cam の手放しは rmdir "$lock" なので、判定は前と同じになる。
待ちが打ち切られた回は、終了コード 2（中断）にした（前は 0 か 1 に数えていた）。S10-stale、S10-holdover、S11 の合図は、#72 より前・#72・直した cam のどれでも同じ並びに決め打ちになるよう置き直した（各スクリプトの冒頭に書いた）。
gatecmd に、本物を呼んだ後に待つ after.<鍵> と、どれか1つを待つ「a|b」の行を足した。lib.sh は mv と rm も偽物にする。

## #72（#54 #55 #56 #60）の後

#72 で同期のロックと書き込みの重なりを直し、本物の cam での再現5本（S10-stale-lock-double-holder、S10-holdover-double-holder、S11-stale-lock-race、S12-profile-overwrite、S12-master-overwrite）は終了コード 0 になった。直す前の cam（8c1b562）では5本とも 1 だった。
このときの Lock.tla は直す前のロックを写したモデルのままだった（#76 で書き直した。上の節）。
下の表は #49 のときの判定で、行番号は 00d59a1 の cam のもの。

対象は worktree の cam（00d59a1 と同じ中身）と menubar/Sources/CamBar（main.swift、Poll.swift）。main（ad51836、#47 と #63）を取り込んだ後も、モデルが写した refresh_one・cmd_sync・sync_claude_json・trust_cwd は中身が変わっていない（関数の本文を diff で比べた）。#47 が変えたのは648行より後で、1〜647行は行番号も同じ。menubar は変わっていない。
道具は TLC（tla2tools.jar v1.8.0、版の表示 2026.12.03.193208、sha256 05d7411488abe0abaa2a9f6c8cbb2a1cfa5003e25775b3b8e4c80999bb32f63e、
https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar を ~/.cache/cam49/tla-v1.8.0/ に置いた）と、OpenJDK 27。
`formal/tla/run.sh` で全部を流し直せる。終了コード 0 は「全部の検査が下の判定どおりの結果になった」、1 は違う結果があったことを示す。
証拠は /Users/konaito/Documents/cam/artifacts/issue-49/tla/ に置いた（run.out、tlc/*.out、再現ごとのフォルダ）。

再現は、偽の HOME、CAM_TEST_KEYCHAIN・CAM_TEST_PS・CAM_TEST_USAGE・CAM_TEST_MANAGED_SETTINGS、偽の claude で本物をふさいで走らせた。
重なりは formal/tla/gate/gatecmd で決め打ちにした。gatecmd は find・mkdir・rmdir・mktemp・chmod の名前で PATH の先頭に置く偽物で、
引数が決めたパスを含むときだけ合図のファイルを待ち、本物を絶対パスで呼んで結果をそのまま返す。走らせる前に command -v で偽物が先頭にあることを確かめる（lib.sh の guard）。

| ID | 判定 | 道具と範囲 | 証拠のパス | 前提とコードとの対応 | 反例なら再現コマンドと出力の要点 |
|---|---|---|---|---|---|
| S10 | 反例 | TLC: cam 3つ、mkdir の試行 MaxTries=2。Lock_clean（古いロックが生じない）では通る。Lock_crash_mutex（同期中に止まった cam のロックが古くなる）と Lock_holdover_mutex（持ったまま1分を超える）で Mutex が破れる。本物の cam で2通り再現 | artifacts/issue-49/tla/S10-stale/、S10-holdover/、tlc/Lock_*.out | Lock.tla。Check=212行前半（-d と find を1歩にまとめた）、RmStale=212行後半、TryMkdir=213〜216行、Work=218〜226行、Release=227行、Crash=同期中の停止、Age=1分の経過。持ち主の情報はディスクに無い | `formal/repro/S10-stale-lock-double-holder.sh`（終了コード 1）: A が古いロックを消して mkdir した後、B の 212行の rmdir が A のロックを消し、B も mkdir に成功。2つが同時に持った。続いて A の 227行が B のロックを消し、B の 227行の rmdir が失敗して B は終了コード 1。`S10-holdover-double-holder.sh`（終了コード 1）: A が持ったままロックの mtime を5分前に戻すと、B が消して入り、同じく2つが同時に持った。1分の経過と古いロックは touch -t で作った |
| S11 | 反例 | TLC: Lock_crash_exit で NoExitBeforeSync が破れる。本物の cam で再現 | artifacts/issue-49/tla/S11/、tlc/Lock_crash_exit.out | 同上。212行と227行は `[[ … ]] && rmdir` の形で、rmdir の失敗が set -e で cam を止める | `formal/repro/S11-stale-lock-race.sh`（終了コード 1）: A と B が古いロックを見て、A の rmdir の後、A の mkdir の前に B が rmdir して失敗。B は何も出さずに終了コード 1 で終わり、ロックを取りに行かず同期もしない（起動用コマンドは `|| true` なので claude は同期なしで起動する）。S10 の後半と同じく、227行の失敗でも終了コード 1 になり、203行の upgrade_launchers は走らない |
| S12 | 反例 | 本物の cam で2通り再現（TLA+ は使っていない）。Claude Code の役はハーネスで、Claude Code 本体は走らせていない。重ならない対照では値が残ることを同じスクリプトで確かめた | artifacts/issue-49/tla/S12-profile/、S12-master/ | sync_claude_json（573〜605行: 読む→jq→mktemp→chmod→mv）と trust_cwd（607〜648行: mktemp→jq でファイルを読む→chmod→mv）。chmod の前で待たせた | `formal/repro/S12-profile-overwrite.sh`（終了コード 1）: cam sync cto が ceo の .claude.json を書き換える間に ceo へ書いた値（cam が扱わないキーの numStartups・oauthAccount、そのファイルで足した MCP、信頼したフォルダ、共通の項目 theme）が全部消え、次の cam sync ceo でもどのファイルにも戻らない。`S12-master-overwrite.sh`（終了コード 1）: cam trust（起動用コマンドが毎回呼ぶ。書くのは新しいフォルダのときだけ）が ~/.claude.json を書き換える間に書いた同じ4種類が全部消え、次の同期でも戻らない。README の「共通にする `.claude.json` の項目」の節は「MCP の同期では大元が勝つので次の同期で直る」と書くが、消えたのが Claude Code 側の書き込みのときは、MCP も信頼も戻らない。trust_cwd でも起きることは README に無い |
| R4（並行） | 反例 | TLC: cam 2つ、時間は進めない（全部が10分の窓の中）。AtMostOneRun と NoOverlap が破れる。本物の cam で再現 | artifacts/issue-49/tla/R4/、tlc/Refresh_*.out | Refresh.tla。CheckAt=1449〜1453行、CheckLock=1471〜1476行、WriteAt=1490行、Run=1512行。1453〜1490行の ps と command -v は1歩にまとめた。逐次の10分の決まりはここでは見ていない | `formal/repro/R4-concurrent-refresh.sh`（終了コード 1）: 1490行の mkdir -p の前で A を待たせ、B が同じ行に来てから進めると、偽の claude が2回、同時に動いた（両方「更新した」）。README の「cam auto での更新」の節に書いてある既知の制限（同じコマンドの更新が2回走ることがある）と同じ範囲。本物の claude で同じ refresh token を2つが同時に使ったときにトークンが壊れるかは未確認 |
| B1 | 証明（範囲つき） | TLC: refresh() の回数 MaxPoll=4、1回の cam が出す JSON 最大2件、画面の状態は非決定的、cam の終わり方（1件目の前に止まる、1件目の後に動き続ける、失敗、終了後に最後の1件）を全部含む。3,280,158 状態で B1_Alive・B1_NotHandled・B1_Flag が通る。変異（233行の !refreshRunning を外す）では B1_Alive が破れる | tlc/CamBar_safety.out、CamBar_mut_run.out | CamBar.tla。Refresh=main.swift 227〜244行、Emit=Poll.swift 164〜166行・178行、Exit=cam の終了、Deliver=main.swift 242行、Main=received 247〜255行・finished 258〜270行。main キューは1本の FIFO で、同じ回の received は finished より先（親の確認どおり） | — |
| B2 | 証明（範囲つき、「動いている」を finished が main で処理されるまでとした形） | B1 と同じ範囲で B2_NotHandled が通る。「動いている」をプロセスが生きている間とした B2_Alive は、cam が終わってから finished が main で処理されるまでの間だけ破れる（CamBar_B2alive、反例は Refresh→Emit→Main→Exit の4歩）。コードのコメント「更新の cam が終わるまで、アプリがこの値を保つ」の範囲で、害は表示が一瞬遅れるだけ | tlc/CamBar_safety.out、CamBar_B2alive.out | 同上。refreshingNow と usage.refreshing の両方を見た | — |
| B3 | 証明（範囲つき）。活性は公平性の前提つき | 安全: B1 と同じ範囲で B3_Safety（読み取り中が消えるのは今の回のイベントだけ）が通る。前の回のイベントが次の回の読み取り中に処理される状態に実際に届くことを B3_Witness が破れることで確かめた。変異（248行・259行の poll == pollCount を外す）では B3_Safety が破れる。活性: MaxPoll=3 で、cam はいつか終わる（WF Exit）、finished はいつか積まれる（WF Deliver）、main キューはいつか処理される（WF Main）の前提で `loading ~> ~loading` が通る（MaxPoll=4 でも通した記録が tlc/CamBar_full_MaxPoll4_with_liveness.out）。cam が終わる前提を外すと破れる | tlc/CamBar_safety.out、CamBar_live.out、CamBar_witness.out、CamBar_mut_poll.out、CamBar_noexitfair.out | 同上。前提の境目: 1件目の JSON の前で cam が止まったまま終わらないと、loading が残り、refresh() は228行で弾かれ続ける（タイマーも「今すぐ更新」も効かない）。CamBar は claude を外から止めない決まりなので、この前提は cam 側で終わることに頼っている | — |
