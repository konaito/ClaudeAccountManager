# cam と CamBar の暗黙の不変条件（issue #49）

対象は 00d59a1 時点の `cam`（1903行）と `menubar/Sources/CamBar/`。根拠は関数名と行番号で示す。#47 と #50 が cam を書き換えると行番号はずれるので、関数名で引く。

## 洗い出しの方法

次の4つから拾った。この範囲で見つけたものを並べており、これで全部だとは言わない。

1. cam の関数ごとに、入力と出力、書くファイル、呼ぶ外部コマンドを読み、関数が前提にしている条件を書き出した
2. コメントの「〜ので」「〜しない」「〜だけ」の約束を拾った
3. README の約束（「消えない」「書かない」「1つずつ」「同じ」）を拾った
4. tests/*.sh の期待値が、どの性質の一例になっているかを見た

## 判定の言葉

| 判定 | 意味 |
|---|---|
| 証明 | 道具（z3、TLC）が、書いた範囲の全部の入力で性質を通した。モデルとコードの対応は前提として書く |
| 有界検査 | 本物の cam を、範囲を明記して全部の組み合わせで走らせ、性質を確かめた |
| 論証 | 手で論じただけ。道具は通していない |
| 反例 | 性質が成り立たない入力か順序を見つけ、本物の cam で落ちるのを見た |
| 直った（再現） | 反例の再現が、直した cam で終了コード 0 になった。直す前の cam では同じ再現が 1 になるのを見た。再現した並び以外の順序は、道具で調べていない |

## 結果の内訳

56件の判定の内訳は次のとおり。範囲の一部で通り、残りで反例が出たものは「一部が反例」に数えた。

| 判定 | 件数 | ID |
|---|---|---|
| 証明 | 17 | A1〜A9、A2b、A10、A11、A12、L2、B1〜B3（B1〜B3 は TLC の範囲つき。A2b と A10 は #61 で直した後の判定） |
| 有界検査 | 26 | U1〜U4、R1〜R3、R5、R6、S1、S3〜S9、S13、S14、L3、L5、E1、E3、B4、B5、B8（S5、S6、S7、S14 は #64〜#69 で直した後の有界検査） |
| 論証 | 4 | E2、S15、L1、L4（S15 は権限の有界検査つき。L1 と L4 は再現の通過つき） |
| grep で確認 | 1 | B6 |
| 反例 | 0 | なし |
| 一部が反例 | 3 | R4、S10、S16（S10 は #77 を直した後も、TLC で cam 4つの反例が残る。#79） |
| 直った（再現） | 5 | S2、S11、S12、B7、S17（S2・S11・S12・B7 は #72 で直した。S2 はロックを取れたときの有界検査つき。S11 は TLC の活性つき。S17 は #70 で直し、有界検査つき） |

反例から作った issue は15件。#54（S2）、#55（S10・S11）、#56（S12）、#57（E1）、#58（L1）、#59（L4）、#60（B7）、#61（A2b、設計の確認）、#64（S7）、#65（S5）、#66（S6）、#67・#68・#69（S14。#69 は意図の確認）、#70（S17、意図の確認）。README に既知の制限として書いてある R4 の並行と S16 の一部は、issue にしていない。有界検査で通した L3 は、読み方を #73 で本人に確かめ、意図どおりと決まった。#54・#55・#56・#60 は #72 で直し、S2・S10・S11・S12・B7 の再現7本は終了コード 0 になった。#72 の後に見つかった S10 の穴（#77）は直し、Lock.tla を今の作りに書き直した（#76）。その TLC で見つかった、pid を読んでから kill -0 までにロックが替わる穴も同じ PR で直した。残りの穴は #79 にした。#64〜#68（S5、S6、S7、S14）は直し、#69 はプロファイルに元からある外を指すリンクを残すのを意図どおりと決めた。S5・S6・S7・S14 の再現8本（#64〜#69 のときに足した S6-gh-null-need と S7-nonobject-projects を含む）は終了コード 0 になった。

#61（A2b）は、Fable で使った量が全モデルの週枠にも数えられると判断し、見ている週枠のそれぞれで保護枠を残す形に choose_of を直した。直す前の判定は、A2b が反例、A10 が一部が反例だった。

#57（E1）、#58（L1）、#59（L4）は PR #74 で直した。この3件の判定は、直した後の cam で付け直した。直す前の判定はどれも反例で、各行に書いた。

## 一覧

種類は、安全（悪いことが起きない）、収束（同期の後にそろう）、保存（値が消えない）、排他、停止、対応（二つの実装の値が一致する）、原子性で分けた。

### A. cam auto の選び方（choose_of 972〜1018行、fallback_of 940〜955行、mask_fable 1315〜1318行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| A1 | normal と fallback で選ぶコマンドは、値が分かり（ok か5時間以内の cached）、5時間枠・全モデルの週枠・（見るなら）Fable の週枠がどれも100%未満 | choose_of、README「cam auto の選び方」 | 安全 | z3 | 証明（z3） |
| A2 | normal で選ぶコマンドは H ≥ ΔH かつ W − ΔW ≥ R を満たす（保護枠を残す） | choose_of 997行 | 安全 | z3 | 証明（z3） |
| A2b | normal で選ぶコマンドは、見ている週枠のそれぞれで保護枠を残す（全モデルの週枠でも W7 − ΔW ≥ R7、Fable の週枠を見るときは Wf − ΔW ≥ Rf） | choose_of の keep、README「cam auto の選び方」の手順2 | 安全 | z3 | 証明（z3 の A2b と A2c）。#61 で直した。直す前は反例で、formal/repro/A2b-fable-reserve.sh が終了コード 1 だった |
| A3 | 通常候補が1つでもあれば normal になる | choose_of END | 安全 | z3 | 証明（z3） |
| A4 | normal の選択はスコア最小で、同点ならコマンド順で先 | choose_of 1000行 | 対応 | z3 | 証明（z3） |
| A5 | fallback の選択は（優先度 k、スコア）の辞書式で最小で、同点ならコマンド順で先 | choose_of 1006〜1008行 | 対応 | z3 | 証明（z3） |
| A6 | none と unknown のときは、値の分かる使えるコマンドが無い。none のときは値の分からないコマンドも無い | choose_of END | 安全 | z3 | 証明（z3） |
| A7 | none の時刻は、上限の枠のリセットの遅いほうを行ごとに取った値の最小。リセット時刻の分からない枠を持つ行は数えない | choose_of 979〜987行 | 対応 | z3 | 証明（z3） |
| A8 | スコアの計算でゼロや負の数で割らない | choose_of 989〜1007行 | 安全 | z3 | 証明（z3） |
| A9 | choose_of が unknown のとき、fallback_of は空でない名前を返し、それは値の分からないコマンド | fallback_of、issue #18 | 安全 | z3 | 証明（z3） |
| A10 | mask_fable は、Fable を見ないコマンドを候補から外さない（候補の集合を広げるだけ） | mask_fable、issue #43 | 安全 | z3 | 証明（z3）。使える行、通常候補、使える状態のどれも減らない。通常候補が減ることがある反例（A10b）は、#61 で A2b と一緒に直った |
| A11 | auto_refresh_targets の名前は、どれも choose_of が値を使えないコマンド | auto_refresh_targets 1531行 | 対応 | z3 | 証明（z3） |
| A12 | トークンの期限切れの判定が usage_of・token_valid・refresh_one で一致する | usage_of 837行、token_valid 1540行、refresh_one 1441・1466行 | 対応 | z3 | 証明（z3、整数） |

### U. 使用率と控え（usage_of 831行、usage_row 882行、collect_usage 915行、auto_refresh 1548行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| U1 | 控えのリセット時刻を過ぎた枠は、使用率 0 とリセット時刻 0 で出す | usage_row 898〜900行 | 対応 | 有界検査 | 有界検査（1554通り） |
| U2 | トークンの期限が切れていれば、使用率の API を呼ばない | usage_of 837行、issue #17 | 安全 | 有界検査 | 有界検査（1554通り） |
| U3 | collect_usage は1コマンド1行を、コマンド順で出す | collect_usage | 対応 | 有界検査 | 有界検査（60通り） |
| U4 | auto_refresh は行の数と並びを変えず、トークンが期限内になったコマンドの行だけを取り直す | auto_refresh | 対応 | 有界検査 | 有界検査（250通り） |

### R. cam refresh（refresh_one 1425〜1524行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| R1 | 期限の5分前より前は claude を走らせない | refresh_one 1441行 | 安全 | 有界検査 | 有界検査（6383/6480通り。formal/runtime/RESULT.md） |
| R2 | 期限の前に、同じ設定ディレクトリの claude が動いていれば走らせない | refresh_one 1464〜1470行、issue #37 | 安全 | 有界検査 | 有界検査（6383/6480通り。formal/runtime/RESULT.md） |
| R3 | ロック（.oauth_refresh.lock、<dir>.lock）があれば走らせない | refresh_one 1474行 | 安全 | 有界検査 | 有界検査（6383/6480通り。formal/runtime/RESULT.md） |
| R4 | 同じコマンドの claude は10分に1回まで | refresh_one 1449〜1453・1490行 | 排他 | 有界検査、TLA+ | 逐次は有界検査（6383/6480通り。formal/runtime/RESULT.md）。並行は反例（README の「cam auto での更新」の節に書いた既知の制限。issue にしない） |
| R5 | refresh token の期限切れか期限不明なら走らせない | refresh_one 1445行 | 安全 | 有界検査 | 有界検査（6383/6480通り。formal/runtime/RESULT.md） |
| R6 | claude は空の一時フォルダで、セッションから継いだ変数を消して走らせる | refresh_one 1495〜1509行 | 安全 | 有界検査 | 有界検査（6383/6480通り。formal/runtime/RESULT.md） |

### S. 同期（sync_profile 180行〜sync_claude_json 598行、trust_cwd 607行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| S1 | ロックを取れた同期の後、ログイン済みの全プロファイルの mcpServers は大元と同じ | sync_all_claude_json、README の「何が分かれて何が共通か」の節 | 収束 | 有界検査 | 有界検査（1715通り） |
| S2 | プロファイルで足した MCP（大元にも台帳にも無い名前）は消えない | SYNC_PLAN 311〜314行、sync_claude_json の mcpServers の写し方（#72 の後）、adopt_profile_mcp、tests/mcp_sync_test.sh 2 | 保存 | 有界検査、再現 | ロックを取れたときは有界検査（1715通り）。取れないときは反例（#54）だったが、#72 で直った（再現 S2-lockless-mcp-loss が 0） |
| S3 | 大元から消した MCP（台帳にある名前）は大元に戻ってこない | SYNC_PLAN 258行 | 安全 | 有界検査 | 有界検査（1715通り） |
| S4 | 信頼済みのフォルダは減らず、同期の後は全ログイン済みプロファイルに全部の和が入る | SYNC_PLAN 260行、sync_claude_json 591行 | 保存、収束 | 有界検査 | 有界検査（294通り、全生成で4250通り） |
| S5 | 何も変わっていなければ、2回目の同期はどのファイルも書かない | apply_sync_plan の説明、issue #26 | 冪等 | 有界検査 | 有界検査（#65 で直した。前は、初めての起動の直後の2回目の同期が控えを1回書き直す反例だった） |
| S6 | SYNC_PLAN の書くファイルの一覧と、sync_claude_json が中身を変えるファイルが一致する | SYNC_PLAN の説明 244〜245行 | 対応 | 有界検査 | 有界検査（#66 で直した。前は null の扱いの食い違いによる反例で、値の差は無かった。明示的な null と、githubRepoPaths の値が null の鍵は、どちらも「無い」と同じとみなし、書かない） |
| S7 | ロックを取れた同期の後、大元と全プロファイルで共通の項目（/config の項目、ローカル MCP、githubRepoPaths、外部 include の承認）がそろう | SHARE_PLAN、issue #45 | 収束 | 有界検査 | 有界検査（2106通り。githubRepoPaths が [] の入力を含む）。#64 で、githubRepoPaths か projects がオブジェクトでないと jq で止まりロックを残す反例を直した。projects が [] の入力は再現1本（S7-nonobject-projects）だけで、有界検査の生成には入っていない |
| S8 | 1つのファイルだけで変えた共通の項目は、そのファイルの値が全部に写る（前の値に戻されない） | SHARE_PLAN 283〜286行 | 保存 | 有界検査 | 有界検査（top・lm・gh の生成） |
| S9 | 同期は、管理しない値（oauthAccount など、共通の項目・MCP・信頼済みフォルダ以外）を変えない | sync_claude_json、apply_share | 保存 | 有界検査 | 有界検査（4250通り） |
| S10 | 同期のロック（~/.cam/.sync.lock）は、同時に2つの cam が持たない | sync_all_claude_json と sync_lock_stale・sync_lock_clear_stale・sync_lock_release（205〜289行）、README の「何が分かれて何が共通か」の節の「同期は `~/.cam/.sync.lock` で1つずつにします」の段落 | 排他 | TLA+、再現 | 一部が反例。#55 は #72 で、#77（解放の途中で1分を超えて止まると、ほかの cam が消して取り直せた）は pid を入れたまま名前を変えてから消す形にして直した。同じ PR で、TLC で見つかった「pid を読んでから kill -0 までに持ち主が手放して終わり、別の cam が取り直したロックを消す」穴も、kill -0 の後に pid を読み直す形にして直した。TLC（Lock.tla、#76 で今の作りに書き直した）では、cam 3つ・どの行でも止まる・残りから始める範囲（449,005 状態）と、cam 4つで消す役の中では止まらない範囲（27,490,544 状態）で通る。どちらも前提「mkdir から1分以内に pid を書く」「.sync.break を1分以内に手放す」つき（外すと反例）。cam 4つで、消す役の中で止まった cam の .sync.break が残っていると破れる（#79、本物の cam での再現は未作成）。再現4本（S10-stale、S10-holdover、S10-release-window、S11）は直した cam で10回とも 0、打ち切りなし。S10-release-window は 7381f8d の cam で10回とも 1。読み直しの穴は合図で止められない組み込みの間なので、tests/sync_lock_test.sh の8で kill を差し替えて確かめた（7381f8d の cam で落ちる） |
| S11 | 古いロックがあっても、同期は止まらずに進む | sync_lock_clear_stale 230行、sync_lock_release 250行 | 停止 | TLA+、再現 | 反例（#55）だったが、#72 で直った。再現は合図を置き直し、#72 より前の cam（8c1b562）で 1、7381f8d と直した cam で 0、打ち切りなし（#76）。TLC の Lock_fix_live（公平性つき、cam 3つ）で、止まらなかった cam はいつか同期を終える（SyncEnds）が通る |
| S12 | cam と Claude Code の .claude.json の書き込みが重なっても、値は消えない | sync_claude_json、replace_if_unchanged、trust_cwd、README の「共通にする `.claude.json` の項目」の節の「動いているセッションの Claude Code も `.claude.json` を書きます」から「次の重なりは防げず」の箇条まで | 保存 | 再現 | 反例（#56）だったが、#72 で直った（再現2本が 0）。読み直してから置き換えるまでの間の書き込みは防げない（README の「次の重なりは防げず」の箇条に書いた既知の制限） |
| S13 | プロファイルにあった実体は捨てず、~/.claude か .cam-replaced に移す | adopt 156〜177行 | 保存 | 有界検査 | 有界検査（528通り） |
| S14 | アカウントごとの名前（PER_ACCOUNT）は ~/.claude へのリンクにならず、それ以外の名前は ~/.claude へのリンクになる | sync_profile、unlink_per_account、PER_ACCOUNT 74行 | 安全 | 有界検査 | 有界検査（528通り）。#67（~/.claude の .cam-replaced で止まる）と #68（相対パスのリンクを消さない）は直した。#69 で、プロファイルに元からある外を指すリンクは張り替えないと決め、S14 の「~/.claude へのリンクになる」の例外にした（README「共通にするもの」） |
| S15 | cam が書く .claude.json は、一時ファイルから mv で置き換え（読み手は書きかけを見ない）、権限は 600 | sync_claude_json、trust_cwd、adopt_write_master | 原子性 | 論証、有界検査 | 論証（書き込み箇所89行の分類）と有界検査（権限 600） |
| S16 | settings.json の model に本人が選んだモデルは、cam が書き換えない | model_plan 354〜365行、apply_model_plan | 保存 | 有界検査、再現 | 控えと違う値・控えが無いとき・リンクは有界検査（135通り）。控えと同じ値を本人が選んだときは反例（README「/model と effort」の既知の制限。issue にしない） |
| S17 | trust_cwd の後、全ファイルで、起動したフォルダから Claude Code がたどる範囲のどこかが信頼済み。ホームフォルダは書かない | trust_range_v・trust_cwd、issue #24・#70 | 安全 | 有界検査 | 有界検査（7776回）。~/.git があるときの反例は、#70 で「一番上がホームなら起動したフォルダを書く」と決めて直した |

### L. コマンドの管理と起動（cmd_add 713行、cmd_remove 779行、upgrade_launchers 678行、cmd_auto 1345行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| L1 | cam remove は cam 本体を消さない | cmd_remove。cmd_add 725行と cmd_refresh 1574行は cam を断る | 安全 | 再現 | 論証と再現。cmd_remove は消す前に cam という名前を断り、valid_name は英小文字で始まる名前だけを通すので、CAM や Cam でも消えない。formal/repro/L1-remove-cam.sh は通る。直す前は反例（#58、PR #74 で直した） |
| L2 | cam remove はプロファイルの外を消さない（名前の正規表現が / と .. を通さない） | valid_name 96行、cmd_remove 787行 | 安全 | z3 | 証明（z3） |
| L3 | upgrade_launchers は cam が作った起動用コマンドだけを書き換える | upgrade_launchers 686〜690行 | 安全 | 有界検査 | 有界検査（21回、97件）。「cam が作った」を「2行目が cam の形」と読んだ場合で、この読み方は本人確認済み（#73。手で足した行が消えることも含む。README に書いた） |
| L4 | cam auto と cam usage は、どの環境変数の組でも終わる | watches_fable_v | 停止 | 再現 | 論証と再現。watches_fable_v は、たどった別名の環境変数を覚え、同じものに2回来たら止まる。別名は3つなので、呼び直しは3回までで終わる。formal/repro/L4-alias-cycle.sh は通る。直す前は反例（#59、PR #74 で直した） |
| L5 | Fable の名前を含むモデルでは、Fable の週枠を必ず見る | watches_fable_v、issue #43 | 安全 | 有界検査 | 有界検査（45通り） |

### E. cam re（perm_of_args 1630行、re_record 1677行、cmd_re 1804行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| E1 | cam re が足す権限の指定は、元のセッションが付けていたものに含まれる（前より強い権限にならない） | perm_of_args の説明 1629行 | 安全 | 有界検査 | 有界検査（formal/misc/perm_e1.py、長さ4までの argv 13783通り、反例0）。formal/repro/E1-perm-escalation.sh も通る。直す前は反例（#57、PR #74 で直した） |
| E2 | 記録から claude に渡す語は RE_PERM_WORDS に合うものだけ | cmd_re 1842〜1844行 | 安全 | z3 | 論証 |
| E3 | cam re は、動いているセッションと、別のシェルが同じ tty を使い回した記録を開かない | cmd_re 1826〜1830・1854行 | 安全 | 有界検査 | 有界検査（1296通り）。注記あり |

### B. CamBar（menubar/Sources/CamBar/main.swift、Poll.swift）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| B1 | --refresh を付けた cam は同時に1つまで | main.swift refresh()・finished() | 排他 | TLA+ | 証明（TLC、範囲つき） |
| B2 | 更新中の表示（refreshingNow が空でない）は、--refresh の cam が動いている間だけ | main.swift received()・finished() | 対応 | TLA+ | 証明（TLC、範囲つき）。注記あり |
| B3 | 前の回の JSON や終了で、次の回の「読み取り中」を消さない。cam が終われば「読み取り中」は必ず消える | main.swift pollCount | 安全、活性 | TLA+ | 証明（TLC、範囲つき。活性は公平性の前提つき） |
| B4 | 画面が消えているか、スリープの通知の後は --refresh を付けない | Poll.swift DisplayState、Cam.poll | 安全 | 有界検査 | 有界検査（27通り） |
| B5 | cam usage --json の出力は、どれも CamBar の Usage として読める | usage_json 1075行、main.swift Usage | 対応 | 有界検査 | 有界検査（672件） |
| B6 | CamBar の staleSeconds は cam の STALE_SECONDS と同じ値 | main.swift staleSeconds、cam 91行 | 対応 | grep | grep で一致を確認 |
| B7 | CamBar が「古い控え」として5時間枠を「不明」と出すコマンドは、cam が値の分からないコマンドとして扱ったものと一致する | main.swift isStale、choose_of 1117行、usage_json 1224行、cmd_usage 1305行 | 対応 | 再現 | 反例（#60）だったが、#72 で直った（再現が 0） |
| B8 | CamBar のタイトルは、JSON の best とその five_hour。best は choice が normal か fallback のときの choose_of の結果 | menuTitle、usage_json 1102行 | 対応 | 有界検査 | 有界検査（672件） |

## 道具と、その選び方

| 領域 | 道具 | 選んだ理由 | 前提とコードとの対応 |
|---|---|---|---|
| A（選び方）、A12、L2 | z3（`uv run --with z3-solver`） | choose_of は行の値から結果を決める純粋な関数で、比べ方と割り算の性質は実数の制約として全部の入力について問える。期限切れの判定は整数の式。名前の正規表現は z3 の正規表現の理論で全部の文字列について問える | `formal/z3/choose.py` は awk を1行ずつ書き写した実数のモデル（行番号はコメント）。行は3行。awk の倍精度とのずれは `formal/z3/diff.py` が本物の awk と 3000件×2 の入力で突き合わせ、ずれ0。倍精度について証明したわけではない |
| B1〜B3、S10、S11、R4（並行） | TLA+ と TLC（tla2tools.jar v1.8.0） | ロックと CamBar の状態の変わり方は、交互の並びの全部を調べる必要があり、モデル検査が定番 | `formal/tla/RESULT.md` に、アクションとコードの行の対応、調べた状態の数と範囲（B1〜B3 は MaxPoll=4、3,280,158 状態）を書いた。TLC の反例は、本物の cam で決め打ちに再現してから反例とした |
| U、R、E1、E3、L3、L5、B4、B5、B8、S（同期） | 本物の cam を偽 HOME で網羅して走らせる有界検査 | 判定がファイルと外部コマンドの組み合わせで決まり、モデルに書き写すとコードとの対応が崩れやすい。範囲を決めて本物を全部の組み合わせで走らせるほうが、確かめた範囲がはっきりする | 範囲は各 RESULT.md（`formal/runtime/`、`formal/sync/`）と `formal/misc/*.py` の冒頭に書いた。偽 HOME、CAM_TEST_*、偽の claude でふさぎ、本物の ~/.cam・Keychain・API には触れていない |
| S12、S2 などの再現 | 偽のコマンド（find・mkdir・rmdir・chmod）で重なりを決め打ちにする | 重なりの順を毎回同じにして、落ちることを確かめられる | `formal/tla/gate/gatecmd`。偽物は合図を待つだけで、本物の結果をそのまま返す |

全部を流し直すには `formal/run_all.sh` を使う。反例の再現は、直る前の cam で終了コード 1 になるのが見込みどおりで、直ると 0 になって「見込みと違う」と出る。直った再現（S2、S10、S11、S12、B7 の7本と、#77 の S10-release-window、#64〜#68 の S5・S6・S7・S14 の7本）と、#69 で意図どおりと決めた S14-foreign-link-kept は、0 を見込みにしてある。

## 注記

- E3: claude の pid は生きているのに `~/.claude/sessions/<pid>.json` が無いと、cam re はそのセッションが動いていないとみなして起動する（1296通りのうち66通り）。cam の定義どおりなので反例に数えない。Claude Code が sessions のファイルを書く前の短い間は、同じセッションを二重に起動しうる
- B2: 「動いている」を「finished が main スレッドで処理されるまで」とした形で証明した。「cam のプロセスが生きている間」と取ると、cam が終わってから finished が処理されるまでの一瞬だけ成り立たない。害は表示が一瞬遅れるだけ
- B3 の活性: cam がいつかは終わることを前提にしている。1件目の JSON を出す前に cam が止まって終わらないと、「読み取り中」が残り、次の読み取りはずっと始まらない
- E2: jq の `test` の `$` は、末尾の改行の前でも合う（`"plan\n"` が通る）。読み出しの `jq -r '.[]'` で改行が落ちて `plan` になるだけで、ほかの語は入らない（jq 1.7.1 で確かめた）
- A12: 時刻は単調に進む（refresh_one の now は usage_of の now 以降）ことを前提にした
- S10・S11 の再現の合図: #72 のときは、直した cam で B が先に `.sync.break` を取る回があり、ハーネスの待ちが8秒で打ち切られてから終了コード 0 になっていた（#76）。#77 の PR で、どの版の cam でも同じ並びになるよう合図を置き直し、打ち切られた回は終了コード 2（中断）にした
- S10 の前提: pid の無いロックと `.sync.break` を1分で古いとみなす決まりは、「生きている cam は mkdir から1分以内に pid を書く」「`.sync.break` を1分以内に手放す」ことを前提にしている。機械のスリープなどでこの間に1分を超えて止まると、2つが同時に持ちうる（TLC の Lock_fix_nopid、Lock_fix_nobreak）
- S10 の #77: pid を消すとロックの mtime は新しくなる（APFS で確かめた）。#72 の解放で穴が開くのは、A が rm と rmdir の間で1分を超えて止まったときだけだった。再現は touch -t で1分の経過を作った
- S12 と R4（並行）の再現は、Claude Code 本体と本物の claude を走らせていない。消えた oauthAccount が何に響くか、2回の更新で本物のトークンが壊れるかは確かめていない
- S1・S4・S7 の「同期の後」（#101 段2）: 起動用コマンドの同期（`cam sync <名前> --trust --bg`）は、計画を前と同じく1回だけ立て、書く順も settings.json の model を前に移したほかは前と同じにして、起動するプロファイルの `.claude.json` を書いた時点で claude を exec させ、残りを裏で書く。そのため「同期の後」を次の2つに分けて読む
  - (a) 起動する claude が読む、起動するプロファイルの `.claude.json` は、claude の exec より前に同期が済んでいる。settings.json の model も exec より前に書く。どの claude にとっても、自分の `.claude.json` が起動の前にそろっているという保証は前と同じ
  - (b) ほかのプロファイルの `.claude.json` と `~/.claude.json`、共通の値の控え（`~/.cam/shared-config.json`）は、裏の cam がロックを手放した時点で済んでいる。裏の cam はロックを取ってから手放すまで同じ1つのプロセスで、ロックの持ち方は前と同じ（S10 の Lock.tla はそのまま当てはまる）
  - 例外として、プロファイルで足した MCP を大元に取り込む回と、読めない `.claude.json` があって1つずつ同期する回は、前と同じく全部を exec より前に書く。直接打つ `cam sync <名前> [--trust]` も前と同じく全部を書いてから終わる。有界検査（formal/sync）と verify-cam の prefix_* は、この同期の形を走らせている
