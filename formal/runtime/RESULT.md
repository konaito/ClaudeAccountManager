# formal/runtime の結果（issue #49）

対象は worktree の cam（00d59a1 と同じ中身）と menubar/Sources/CamBar。main（ad51836）を取り込んだ後の cam での結果は、下の「run.sh --quick」の2つ目の段落に書いた。15件はどれも有界検査で、反例は見つからなかった。
どの検査も偽の HOME（mktemp -d）で走らせた。CAM_TEST_KEYCHAIN、CAM_TEST_PS、CAM_TEST_API か CAM_TEST_USAGE、CAM_TEST_MANAGED_SETTINGS も使い、PATH の先頭に偽の claude を置いた。
走らせる前には毎回 guard を通した。guard は、HOME が一時ディレクトリであること、claude が偽物（目印の行つき）を指すことを確かめる。claude が無いはずの回では、見つからないことを確かめる。
証拠は /Users/konaito/Documents/cam/artifacts/issue-49/runtime/ に置き、PR の前に runtime-00d59a1/ へ写した。run.sh を流し直すと runtime/ は上書きされるので、下の表の数字は runtime-00d59a1/ のログと合わせて読む。各検査のログ（<名前>.log）と、B5・B8 で読んだ JSON（json/、json-b4/、json-grid/）がある。
期待値は、cam の関数を呼ばずに、検査の側で別に書いた判定にした。ただし書く前に cam は読んでいる。docs/invariants.md に無い規則は、コードの動きを期待値にした。R の「expiresAt が分からなければ走らせない」「claude が PATH に無ければ走らせない」と、L3 の「2行目が cam の形なら書き換える」がこれに当たる。
cam の関数の出力と比べたものも2つある。L3 で書き換えた後の中身（launcher_text_v）と、B8 で比べる choose_of の名前。
L3 の binary と glob-name の2種類は、はじめ「書き換わらない」を期待値にしていて落ちた。その後、2行目が cam の形だから書き換わるのが cam の動きだとして、期待値を直した。

| ID | 判定 | 道具と範囲 | 証拠のパス | 前提とコードとの対応 | 反例なら再現 |
|---|---|---|---|---|---|
| U1 | 有界検査 | usage_check.sh。トークン（ファイル無し・空・expiresAt 無し・過去・先・数でない）6種 × API の応答（200 で Fable あり・なし・five_hour が null・429・401・500・壊れた本文）7種 × 控え37種（無い・5列の古い形で r5 r7 が各 0・過去・先の9種・7列で r5 r7 rf が各 0・過去・先の27種）の1554通り | usage_check.log | usage_row（882行）を、cam の case より前を子シェルで読んで呼んだ。控えの値は行全体を期待値と比べた | なし |
| U2 | 有界検査 | U1 と同じ1554通り。CAM_TEST_API_LOG の行数で、API を呼んだ回数を見た。U3 と U4 でもコマンドごとの回数を見た | usage_check.log | usage_of（831行）。「期限切れ」は expiresAt が数で、今以下のとき | なし |
| U3 | 有界検査 | collect_usage。コマンド1〜5個（名前に - と _ を含む）× 先頭のコマンドの API を FIFO で1秒遅らせるか × cam と隠しファイルを ~/.cam/bin に置くか × 3回の60通り。遅らせた回は、終わる順とコマンド順が逆になる | usage_check.log | collect_usage（915行）。コマンド順は、別の bash で ~/.cam/bin/* を glob した順とした | なし |
| U4 | 有界検査 | auto_refresh。3コマンドがそれぞれ5状態（期限内で対象外・期限切れで対象外・期限切れで対象で更新が通る・期限切れで対象だがロックで飛ぶ・期限内で対象）を取り、偽の claude が期限を延ばすか（extend・noop）の 5^3×2=250 通り。各通りで、本物の入口 cam usage --json --refresh も走らせた | usage_check.log | auto_refresh（1548行）。取り直すのは、対象のうち終わった後にトークンが期限内のもので、それ以外の行は文字列が元と同じ | なし |
| R1 | 有界検査（6383/6480通り） | refresh_check.sh の6480通りのうち6383通り（下の R6 まで共通）。コマンドの種類（プロファイル・--default）× expiresAt（無い・60秒前・2分後・4分50秒後・5分10秒後・1時間後）× refreshTokenExpiresAt（無い・60秒前・1日後）× refresh-at（無い・60秒前・9分50秒前・10分10秒前・20分前・壊れた中身）× 動いている claude（無い・同じ設定ディレクトリ・別）× ロック（無い・.oauth_refresh.lock のフォルダ・その壊れたリンク・<dir>.lock のファイル・その壊れたリンク）× claude が PATH にあるか。時刻は通りごとに取り直し、境目は ±10 秒にした。最後の全範囲の実行は6383通りで中断し、残っているログでは ok 19485件、失敗0。22f7fa3 に書いた「19776件の確認で失敗0」は前の実行の数字で、そのログは残っていない。中断で流れなかった97通りは「確かめていないこと」に書いた | refresh_check.log | refresh_one（1425〜1524行）を cam refresh <名前> で呼んだ。その規則だけが止める通りは R1=72（6480通りで数えた数。うち9通りは中断で流れなかった97通りに入る） | なし |
| R2 | 有界検査（6383/6480通り） | 同上。その規則だけが止める通りは R2=16 | refresh_check.log | 動いている claude は CAM_TEST_PS の行で置いた。running_pids_of（1411行）が数える形で、--default は CLAUDE_CONFIG_DIR=/ を持たない行 | なし |
| R3 | 有界検査（6383/6480通り） | 同上。R3=224 | refresh_check.log | ロックの判定は -e か -L（1474行） | なし |
| R4（逐次） | 有界検査（6383/6480通り） | 同上。R4=28。各通りで cam refresh を2回続けて走らせ、2回目は claude を呼ばないことを見た。走らせた回は refresh-at に時刻を残すこと、走らせなかった回（claude が PATH に無いときを含む）は refresh-at を変えないことも見た | refresh_check.log | 逐次だけ。並行は別の孫（TLA+）の担当 | なし |
| R5 | 有界検査（6383/6480通り） | 同上。R5=112 | refresh_check.log | refreshTokenExpiresAt が無いときと、今以下のとき | なし |
| R6 | 有界検査（6383/6480通り） | 同上。claude を呼ぶはずの56通りの全部を見た。偽の claude が記録した env に、^(ANTHROPIC_\|CLAUDE_CODE_\|CLAUDE_PLUGIN_) と CLAUDECODE・CLAUDE_PID・CLAUDE_EFFORT・CLAUDE_ENV_FILE が無いこと（呼ぶ側で18個立てた）を見た。CLAUDE_CONFIG_DIR は、プロファイルならその設定ディレクトリで、--default なら無いこと、HOME は残ることも見た。cwd は空で、呼んだフォルダでも HOME の下でもなく、終わった後に消えていること、標準入力が空であることも見た | refresh_check.log | 消す変数の一覧は1500行。このセッションが実際に継いでいる変数のうち一覧に当たらないのは AI_AGENT と CODEX_COMPANION_SESSION_ID で、Claude Code の変数ではない | なし |
| E3 | 有界検査 | re_check.sh。記録2件（古い S1 と新しい S2）のそれぞれで、シェルとの対応（同じ・pid が違う・開始時刻が違う）× 会話の保存（あり・なし）× 動き（無い・sessions のファイルがあり pid が生きていて開始時刻も同じ・procStart が空で pid が生きている・pid が死んでいる・pid が別のプロセスに使い回されている・pid は生きているが sessions のファイルが無い）を取り、(3×2×6)^2=1296 通り。2856件の確認で失敗0。起動したのは264通り | re_check.log | cmd_re（1804行）と re_running_pid。プロセスは CAM_TEST_PROCS で置き、起動先は ~/.cam/bin/aa の偽物にした。「動いている」は cam の定義（sessions のファイルと、生きている pid と、procStart）による | なし。ただし、claude の pid は生きているのに sessions/<pid>.json が無いと、cam からは見えず起動する（66通り）。cam の定義どおりなので反例には数えていない |
| L3 | 有界検査（「cam が作った」を「2行目が cam の形」と読んだ場合。この読み方は #73 で本人確認済み） | launcher_check.sh。~/.cam/bin に20種類を置いた。今の形（プロファイル・既定）、古い形（プロファイル・既定）、本人が行を足したもの、2行目が改行で終わらないもの、2行目の名前が違うもの、2行目の末尾に空白があるもの、CRLF、説明が1行目にあるもの、1行だけのもの、空のファイル、1行目が壊れたファイル、乱数のファイル、リンク、名前が cam のもの、フォルダ、読めないファイル、隠しファイル、名前が p* のものの20種類。1種類ずつ20回と、全部まとめて1回の計21回、cam sync を走らせた。続けて2回目も走らせた。97件の確認で失敗0 | launcher_check.log | upgrade_launchers（678〜696行）。書き換えるかは2行目の形だけで決まる。1行目が壊れたファイルや名前が p* のファイルでも、2行目が cam の形なら書き換わる。これは期待どおりの動きとして数えた | なし。本人が足した行も消える動きは、#73 で本人が意図どおりと決めた。formal/repro/L3-user-line-dropped.sh がこの動きを確かめ、今の cam で終了コード 0 になる |
| B4 | 有界検査 | cambar_check.sh。CamBar --poll --display を on・off・asleep で走らせ、aa（期限内・期限切れ・期限切れで claude が動いている）× bb（期限内・期限切れ・期限切れで5時間以内の控えあり）と組んだ27通り。CAM_BIN は、引数を記録してから worktree の cam を走らせるラッパー。off と asleep では --refresh を付けないこと、claude を呼ばないこと、refresh-at を作らないことを見た。on は対照で、--refresh を付けることと、対象があれば claude を呼ぶことを見た | cambar_check.log、json-b4/ | Poll.swift の Cam.poll と DisplayState。画面の状態は --display の引数で渡したもので、本物の画面と通知は見ていない | なし |
| B5 | 有界検査 | 本物の cam usage --json（--refresh も）が出した JSON 672件を、CamBar --render に通した。内訳は、usage_check の302件、B4 の34件、CAM_TEST_USAGE の網羅の336件。網羅は、0コマンド、1コマンドで10種、2コマンドで10×10 を ANTHROPIC_MODEL の無し・Fable で2回、3コマンドで 5^3。どれも終了コード 0。choice の内訳は normal 484、fallback 53、unknown 123、none 12 | cambar_check.log、json/、json-b4/、json-grid/ | usage_json（1075行）と main.swift の Usage・Account | なし |
| B8 | 有界検査 | B5 と同じ672件。--render の出すタイトルが、best とその five_hour から作った文字（四捨五入は floor(v+0.5)。12.5・99.5・0.5 を含む）と同じであることを見た。best が null でないのは choice が normal か fallback のときだけであることも見た。網羅の336件では、best が choose_of（mask_fable を通した行）の名前と同じであることも見た | cambar_check.log | menuTitle（main.swift 278行）と、usage_json の best | なし |

## 道具と再現

- 全部を流し直すときは formal/runtime/run.sh を使う。終了コードは、失敗があれば 1、中断（範囲が空、偽物を指していない）があれば 2 になる。refresh_check が大半を占め、全体で1時間以上かかる。--quick を付けると、refresh_check だけを216通りにする
- 使った道具は bash 3.2 のループと jq。CamBar は swift build --scratch-path ~/.cache/cam49/cambar-build でビルドした（worktree の外）
- 各検査を全範囲で1回ずつ走らせた結果は次のとおり

| 検査 | 確認の件数 | 失敗 | 終了コード |
|---|---|---|---|
| refresh_check | 19485（6383/6480通りで中断） | 0 | なし（中断） |
| usage_check | 6686 | 0 | 0 |
| re_check | 2856 | 0 | 0 |
| launcher_check | 97 | 0 | 0 |
| cambar_check | 2431 | 0 | 0 |

- run.sh --quick を通しで1回流した。最後の出力は次のとおりで、全文は artifacts/issue-49/runtime-00d59a1/run-quick.out にある。refresh_check の全範囲の最後の実行は6383/6480通りで止まり、集計の行を出していない。refresh_check-full.out には `Terminated: 15` の1行だけが残っている

```
== refresh_check: 終了コード 0（96 秒）      # --quick の216通り、678件
== usage_check: 終了コード 0（851 秒）       # 6686件
== re_check: 終了コード 0（353 秒）          # 2856件
== launcher_check: 終了コード 0（14 秒）     # 97件
== cambar_check: 終了コード 0（183 秒）      # 2431件
== run.sh: 終了コード 0
```

- main（ad51836、#47 と #63）を取り込んだ後の cam（sha256 642d8dec…48e6b4）でも、2026-12-05 に run.sh --quick を1回流した。件数は上と同じで、失敗0、終了コード 0 だった。全文は artifacts/issue-49/runtime/run-quick-ad51836.out にある。#47 は upgrade_launchers（L3）と usage・usage_json（U、B5、B8）を書き換えたが、refresh_one と cmd_re は変えていない。取り込み後の cam では refresh_check の全範囲を流していない

```
== refresh_check: 終了コード 0（27 秒）      # --quick の216通り、678件
== usage_check: 終了コード 0（305 秒）       # 6686件
== re_check: 終了コード 0（155 秒）          # 2856件
== launcher_check: 終了コード 0（7 秒）      # 97件
== cambar_check: 終了コード 0（151 秒）      # 2431件
== run.sh: 終了コード 0
```

## 確かめていないこと

- 時刻の境目は ±10 秒で置いた。expiresAt − 300 = 今 の1秒の境目は締めていない
- R4 は逐次だけ。並行は別の孫の担当
- refresh_check の全範囲のうち、最後の実行が中断して流れなかった97通りは確かめていない。どれも --default で、expiresAt が1時間後、refreshTokenExpiresAt が1日後、refresh-at が9分50秒前（動いている claude が別の7通り）・10分10秒前・20分前・壊れた中身のもの。97通りとも R1 で止まるはずの通りで、claude を呼ぶはずの56通りは全部ログに残っている
- B4 の画面の状態は --display の引数で渡した。本物の CGDisplay と、スリープの通知の受け取りは試していない
- U の API の応答のうち、utilization に空白入りの文字列が来るような形は入れていない
- 本物の claude と本物の Keychain での更新は試していない（偽物だけ）
