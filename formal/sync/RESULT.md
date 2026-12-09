# 同期の不変条件 S1〜S9、S13〜S17 の判定（issue #49）

対象は worktree の `cam`（sha256 `a2ff1e98…5df0`、00d59a1 と同じ中身）。main（ad51836、#47 と #63）を取り込んだ後の `cam`（sha256 `642d8dec…48e6b4`）でも、2026-12-05 に `formal/run_all.sh sync` で全部を流し直し、この表のとおり終了コード 0 だった（1476 秒）。00d59a1 で流したときの証拠は `artifacts/issue-49/sync-00d59a1/` に写した。下の行番号は 00d59a1 の cam のもの。本物の cam を偽の HOME で走らせる有界検査で調べた。`formal/sync/run.sh` が全部を流し直し、この表のとおりなら終了コード 0 を返す。証拠の置き場は `/Users/konaito/Documents/cam/artifacts/issue-49/sync/`（以下 `$ART`）とする。

## #64〜#69 の後

7106bbb の main に #64〜#68 の直しを重ねた `cam`（sha256 `44c3beb6…ae3ca8`）で、2026-12-09 に `formal/run_all.sh repro sync` を1回で流し直し、終了コード 0 だった。sync は 14515 秒かかった。ほかの子の run_all と同時に流したので、負荷平均は 40 を超えていた。証拠は `artifacts/sync-64-69/final/` にある。判定の行は次のとおり。

```
   mcp     1715 件  S5    0 件  S6    0 件  取り込み  481 件  初めての起動  210 件  書いた 1445 件
   trust    294 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動   36 件  書いた  240 件
   top      748 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動  100 件  書いた  668 件
   lm       579 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動    0 件  書いた  492 件
   gh       579 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動    0 件  書いた  492 件
   ext      200 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動   34 件  書いた  172 件
   model    135 件  S5    0 件  S6    0 件  取り込み    0 件  初めての起動    0 件  書いた    0 件
   links  528 件  S14-kept-link（意図どおり）27 件
```

変えたのは次の6つ。

- S5（#65）: 初めての起動では、起動するプロファイルの .claude.json を控えの files に足す。控えの files は、大元を先にし、残りを名前の順に並べる。.claude.json がどこにも無い初回も計画を立てるようにした。前は1つずつの同期に回って控えを書かず、2回目で初めて書いていた。この5通り（mcp の生成の、ファイルが全部無いケース）は、前は S5 を許していたので表に出ていなかった
- S6（#66）: 明示的な null と、githubRepoPaths の値が null の鍵を、SHARE_PLAN と apply_share のどちらでも「無い」と同じとみなし、書かない
- S7（#64）: projects・projects[パス]・githubRepoPaths がオブジェクトでないファイルは、書くときだけ {} に置き換える。信頼済みフォルダの写し（SYNC_PLAN と sync_claude_json）も同じにした。gh の生成で前に止まった 138 通りは、S7・S8 とも通った。projects が [] の入力は生成に入っていないので、再現 `formal/repro/S7-nonobject-projects.sh` を足した。ロックを取った後で cam が止まっても、EXIT の trap でロックを手放す（tests/sync_lock_test.sh の9）
- S14（#67、#68、#69）: .cam-replaced を PER_ACCOUNT に足し、adopt の rmdir が失敗しても止まらないようにした。unlink_per_account は、相対パスのリンクの指す先のフォルダを物理パスに直して ~/.claude と比べる。外を指すリンクを残すのは #69 で意図どおりと決めたので、run.sh は S14-kept-link だけを出てよい落ち方として残した。.cam-replaced が PER_ACCOUNT に入ったので、S14-kept-link は 30 件から 27 件に減った
- run.sh と run_all.sh: 直った反例の許す落ち方（S5、S6、gh の EXIT1:5・EXIT2:5・S7・S8・S8m、links の .cam-replaced と S14-pa-link）を外した。直った再現7本と S14-foreign-link-kept の見込みを 0 にした
- s15.sh: #86 の session_args（サブコマンドの語の一覧の `rm |` を書き込みと拾う）を、書き込みなしとして表に足した。7106bbb の cam でも、この行が無いと s15.sh は落ちる。mutants.sh の no-trust-copy は、projects_obj を通す形に合わせた

## #72（#54 #55 #56 #60）の後

PR #74 の後の main に #72 を重ねた `cam`（sha256 `5e32292f…746c43`）で、2026-12-05 に `formal/run_all.sh z3 misc repro tla sync` を1回で流し直し、終了コード 0 だった（全体で18分36秒、sync は1008秒）。証拠は `artifacts/fix-locks/final_sync/` と `artifacts/fix-locks/final_run_all/` にある。#72 に合わせて変えたのは次の4つ。

- S2 のロックを取れないときの反例は直った。`formal/repro/S2-lockless-mcp-loss.sh` は終了コード 0 になり、run.sh はこれを「直った反例の再現」として 0 を見込む。直す前の cam（8c1b562）では 1 だった
- gh の生成で、2回目の同期の終了コード 5（EXIT2:5）を出てよい落ち方に足した。1回目が S7 の jq の失敗で止まって残したロックを、2回目は pid のプロセスが無いロックとしてすぐ消し（#55）、同じ失敗でもう一度止まる。前の版は1分のあいだロック無しで進み、共通の項目を飛ばして 0 で終わっていた。EXIT2:5 が出たのは、EXIT1:5 が出た 138 通りと同じケースだけ
- s15.sh: #56 で、.claude.json に書く3つ（sync_claude_json、trust_cwd、adopt_write_master）は replace_if_unchanged を通して書くようになった。trust_cwd は trust_write を通す。mktemp → chmod 600 → mv の順は replace_if_unchanged で確かめ、3つがそれを呼ぶことを確かめる形にした。書き込み操作の表に replace_if_unchanged、sync_lock_clear_stale、sync_lock_release を足した
- mutants.sh: 置換が当たらなくなった2本を、同じ所を壊す置換に直した。mode-644 は sync_claude_json の chmod 600 から replace_if_unchanged の chmod 600 へ、always-write は `[[ "$new" == "$cur" && -f "$pj" ]] && return 0` から `[[ "$new" == "$cur" && $had == 1 ]] && return 0` へ。13本の変異は全部、期待した性質で落ちた

## 担当 14 件のまとめ

担当 14 件の内訳は、証明 0、有界検査 10、論証 1、反例 2、直った 1（S2 のロック無し、#72）。S5・S6・S7・S14 は #64〜#69 で直した後の有界検査。

| 判定 | 件数 | ID |
|---|---|---|
| 有界検査（反例なし） | 10 | S1 S3 S4 S5 S6 S7 S8 S9 S13 S14（S5・S6・S7・S14 は #64〜#69 の後。S14 は #69 で決めた例外つき） |
| 論証（権限 600 と一時ファイルの残りは有界検査でも確かめた） | 1 | S15 |
| 直った（#72） | 1 | S2（ロック無しのとき。ロックありは有界検査） |
| 反例 | 2 | S16（README に既知として書いてある場合だけ）、S17（ホームに .git があるときだけ） |

S2・S16・S17 は、範囲の一部で有界検査が通り、残りの範囲で反例が出た。範囲の分け方は表に書いた。下の表の S5・S6・S7・S14 の行は、#64〜#69 の前の判定のまま残した（直した後は上の節）。

## 表

| ID | 判定 | 道具と範囲 | 証拠のパス | 前提とコードとの対応 | 反例なら再現コマンドと出力の要点 |
|---|---|---|---|---|---|
| S1 | 有界検査 | case.sh を mcp の生成の 1715 通りで流した。ファイルは大元・p1（起動）・p2 の3つで、それぞれ「無い」か、MCP の a∈{無し,v1,v2}×b∈{無し,v1} の 7 状態。台帳は{無い, [], [a], [b], [a,b]}の 5 状態。7³×5 で、取り込みが起きたのは 481 通り | `$ART/results-mcp.jsonl` | ロックを取れた cam sync（sync_profile → sync_all_claude_json の got=1、SYNC_PLAN、apply_sync_plan、adopt_write_master、sync_claude_json）。判定は同期の前後のファイルを cam の外の jq で比べる。大元がある回で、ログイン済みの全プロファイルの mcpServers が大元と同じ JSON になり、大元の元の名前の中身は変わらない | |
| S2 | 有界検査（ロックを取れたとき）、反例（取れなかったとき。#72 で直り、再現は 0） | ロックありは S1 と同じ 1715 通り。プロファイルにだけある名前（大元にも台帳にも無い）は、大元と全ログイン済みプロファイルに入る。大元が無い回は、プロファイルの MCP が変わらない。名前で判定し、同じ新しい名前が2つのプロファイルに違う中身であるとき、どちらの中身が残るかは見ていない | `$ART/results-mcp.jsonl`、`formal/repro/S2-lockless-mcp-loss.sh` | sync_all_claude_json 213〜226 行。50 回×0.1 秒待ってもロックを取れないと got=0 で進み、SYNC_PLAN の取り込み（$adopt）をせずに sync_claude_json の `.mcpServers = $m` で上書きする | `formal/repro/S2-lockless-mcp-loss.sh` は終了コード 1。新しいロックを置いて `cam sync ceo` を走らせると、約 5 秒後に大元・ceo・cto のどれも `["a"]` になり、cto にだけあった b が消える |
| S3 | 有界検査 | S1 と同じ 1715 通り。台帳にあって大元に無い名前は、同期の後の大元に無い。同期の後の台帳は大元の名前と同じ | `$ART/results-mcp.jsonl` | SYNC_PLAN 258 行（台帳の名前を取り込みから外す）、apply_sync_plan の write_ledger | |
| S4 | 有界検査 | trust の生成 294 通り。大元・p1・p2 の /w/x を{エントリ無し, false（ほかの値あり）, true}、/w/y を{無し, true}にし、p1 と p2 は「ファイル無し」も入れた（大元は必ずある）。ほかの生成でも毎回判定した（全生成で 4250 通り）。どのファイルでも信頼済みが減らず、ログイン済みの全プロファイルに和が入る | `$ART/results-trust.jsonl` ほか `results-*.jsonl` | SYNC_PLAN 260 行（$t）、sync_claude_json 591 行。大元へは信頼済みフォルダを書かない（apply_sync_plan の大元は共通の値だけ）ので、大元は減らないことだけを見た | |
| S5 | 反例（影響は cam の控え1回分） | 全生成の各ケースで、1回目の同期の後に、何も変えずに2回目を走らせた。偽 HOME の下の全ファイルとリンクの inode・変更時刻・権限・中身を比べた（フォルダは同期のロックで毎回変わるので外した）。落ちたのは 447 通りで、どれも p1 が初めての起動（.claude.json が無い）のケース。初めての起動でないケースは全部通った | `$ART/results-*.jsonl`（fails の `S5:.cam/shared-config.json`）、`formal/repro/S5-fresh-ledger-rewrite.sh` | SHARE_PLAN の ledger の files は、計画の時点で読めたファイル（$objs）だけを入れる。初めての起動では、起動するプロファイルの .claude.json は計画の後にできる | `formal/repro/S5-fresh-ledger-rewrite.sh` は終了コード 1。1回目の後の控えの files は `["~/.claude.json","~/.cam/profiles/cto/.claude.json"]`、2回目の後は ceo が加わって3つになり、2回目が `~/.cam/shared-config.json` を書き直す。.claude.json は書かない。3回目は何も書かない |
| S6 | 反例（影響なし。向きは2つ） | 全生成の各ケースで、偽 HOME の写しに apply_sync_plan と同じ順（取り込み → 計画の取り直し）で本物の関数を呼んだ。計画の need（初めての起動なら起動するプロファイルを足す）と、全ファイルに sync_claude_json を当てて inode が変わったファイルを比べた。落ちたのは top の 160 通りと gh の 117 通り。top の 160 通りはどれも共通の項目に明示的な null があり、明示的な null の無い 384 通りは全部一致した。gh の 117 通りはどれも githubRepoPaths に値が null の鍵がある。sync_plan が失敗して 1 つずつの同期になる 5 通りは対象外とした | `$ART/results-top.jsonl`、`$ART/results-gh.jsonl`、`$ART/cases/top-*`・`gh-*`、`formal/repro/S6-explicit-null-need.sh` | 向き1（top）: SHARE_PLAN の topof は null を「無い」と同じに扱い、need の判定（.top != $top）では同じとみなす。apply_share は c.top の null を「消す」と読み、has(key) なら del する。向き2（gh）: need の判定は .gh（null の値を含む生の値）を $gh（null を除いた値）と比べるので need に入る。apply_share では `.githubRepoPaths.r == null` が成り立つので書き換えない。どちらも意味の上の値（既定）は変わらない | `formal/repro/S6-explicit-null-need.sh` は終了コード 1。cto の `"theme": null` は need に入らない（NEED=0）が、sync_claude_json を当てると theme のキーが消える（CHANGED=1）。本物の cam sync の後も cto には `"theme": null` が残る。gh の向きの例は `$ART/cases/gh-*`（need にあって D に無い） |
| S7 | 有界検査（正しい形の入力）、反例（githubRepoPaths か projects がオブジェクトでない入力） | top 748、lm 579、gh 579、ext 200 通り。軸は次のとおり。top は theme を{無い, null, t1, t2}、lm は projects["/w/x"] を{無し, エントリだけ, mcpServers が {}, {a:v1}, {a:v2}}、gh は githubRepoPaths を{無い, [], {r:null}, {r:[/p1]}, {r:[/p2,/p1]}}、ext は外部 include の承認を{無し, false, true}にした。控えはそれぞれ 2〜5 状態（無い、全ファイルで空、全ファイルで値あり、p2 が控えに無い、壊れた控え）。p1・p2 の「ファイル無し」は top と ext に入れた。正規化の定義は下の「S7・S8 の値の比べ方」に書いた。githubRepoPaths がオブジェクトでないファイルのある gh の 138 通りでは、cam sync が終了コード 5 で止まった。それ以外は全部そろった | `$ART/results-{top,lm,gh,ext}.jsonl`、`formal/repro/S7-nonobject-githubRepoPaths.sh` | SHARE_PLAN と apply_share。SHARE_PLAN はオブジェクトでない githubRepoPaths を {} として読むが、apply_share の `.githubRepoPaths[$e.key] = $e.value` は形を確かめずに書く。sync_claude_json は set -e の下で呼ばれるので、jq の失敗で cam が止まる。ロックを取った後で止まるので、`~/.cam/.sync.lock` が残る | `formal/repro/S7-nonobject-githubRepoPaths.sh` は終了コード 1。ceo の githubRepoPaths が `[]`、cto が `{"o/r":[...]}` のとき、`jq: error: Cannot index array with string "o/r"` で終了コード 5 になる。ロックが残り、githubRepoPaths はそろわない。手で確かめただけだが、projects が `[]` のファイルがあっても、同じく終了コード 5 で止まりロックが残る。Claude Code がこの形を書くかは確かめていない |
| S8 | 有界検査 | S7 の top・lm・gh の生成で、控えと比べて値を変えたファイルの値が全部に写るかを、cam の外で作った期待値と比べた。期待値は次のとおり。変えたファイルが無ければ控えの値。1つの値なら、その値（S8 本体）。違う値が2つ以上なら、変更時刻の新しいほう（S8m、補足）。控えが無い初回の gh は和。2つ以上が別々の値に変わったケースでは、変更時刻の順を3通り試した（top 372、lm 306、gh 306 通り。SHARE_PLAN が mtimes を取り直す経路に入る）。落ちたのは、オブジェクトでない githubRepoPaths で cam が止まった gh の 138 通り（S7 の反例と同じ原因）だけ | `$ART/results-{top,lm,gh}.jsonl` | SHARE_PLAN 283〜286 行の pick、sync_plan の mtimes の取り直し。同じ時刻のときの勝ち負けは範囲外（秒単位でずらした） | |
| S9 | 有界検査 | 全生成の 4250 通り。各ファイルに、管理しない値（numStartups、oauthAccount、projects["/w/z"] の allowedTools と lastCost、/w/x の history）を置いた。管理する値（mcpServers、githubRepoPaths、SHARED_CONFIG_KEYS の 37 キー、projects[*] の hasTrustDialogAccepted・mcpServers・hasClaudeMdExternalIncludesApproved）を除き、空になった projects のエントリを除いた JSON の値が、同期の前後で同じ | `$ART/results-*.jsonl` | sync_claude_json、apply_share、adopt_write_master | |
| S13 | 有界検査 | links.sh の 528 通り。名前 22 個、~/.claude の状態 4 つ、プロファイルの状態 6 つの組み合わせ。名前は PER_ACCOUNT に当たるもの 12 個、惜しく外れるもの（lock、backups2、foo.locked）、隠しファイル、..foo、空白や * を含む名前、.cam-replaced。~/.claude は{無い, ファイル, フォルダ（同じ名前の子と、片方にだけある子）, 外を指すリンク}。プロファイルは{無い, ファイル, フォルダ, ~/.claude を指すリンク, 外を指すリンク, ~/.claude を相対パスで指すリンク}。実体のファイルには1つずつ違う中身を入れ、同期の前の中身が全部、同期の後の ~/.claude かプロファイル（.cam-replaced を含む）に残ることを見た。全部通った（cam が止まった 6 通りでも、実体は残った） | `$ART/results-links.jsonl` | sync_profile の 191〜200 行、adopt 156〜177 行、link_master、unlink_per_account | |
| S14 | 反例（3つ。1つ目は意図の確認が要る） | links.sh の 528 通り（S13 と同じ）。同期の後の ~/.claude の名前ごとに、PER_ACCOUNT に当たる名前はプロファイルで ~/.claude を指すリンクでないこと、当たらない名前はプロファイルで ~/.claude/<名前> を指すリンクであること（相対パスで同じ先を指すものも通す）を見た。落ちたのは次の 3 種類で、それ以外は全部通った | `$ART/results-links.jsonl`、`$ART/cases/links-*`、`formal/repro/S14-*.sh` | (1) sync_profile 194 行の `[[ -L "$dir/$f" ]] && continue` は、リンクなら指す先を見ずに飛ばす。(2) unlink_per_account 139 行は readlink の文字列が "$MASTER/" で始まるかだけを見る。(3) adopt は、残し先 <プロファイル>/.cam-replaced/<時刻>/ と移し元 <プロファイル>/.cam-replaced が重なる。形によって rmdir（170 行、Directory not empty）、mkdir -p（Not a directory）、mv（自分の中への rename）のどれかが失敗し、set -e で止まる | (1) `S14-foreign-link-kept.sh` は終了コード 1。外を指すリンクは、PER_ACCOUNT でない名前でも張り替えない（30 通り）。本人の dotfiles へのリンクを残す意図かもしれない。(2) `S14-relative-per-account-link.sh` は終了コード 1。PER_ACCOUNT の名前で ~/.claude を相対パスで指すリンクは消さない（36 通り）。絶対パスのリンクは消す。cam 自身は相対パスでは張らない。(3) `S14-cam-replaced-in-master.sh` は終了コード 1。~/.claude に .cam-replaced（ファイル、フォルダ、リンクのどれでも）があり、プロファイルに実体の .cam-replaced（ファイルかフォルダ）があると、cam sync が終了コード 1 で止まり、あとの名前にリンクを張らない（6 通り）。実体は残る |
| S15 | 論証と有界検査 | s15.sh で、cam の書き込み操作 89 行を関数ごとに全部挙げて分類した。.claude.json に届きうるのは sync_claude_json、trust_cwd、adopt_write_master の3つだけで、どれも「同じフォルダに mktemp → chmod 600 → mv」の順であることを行番号で確かめた。動的には、全生成の各ケース（inode の変わった .claude.json が 600 か）、trust.sh の書いた回、s15.sh の 644 のファイルで確かめ、全部 600 だった | `$ART/s15-writes.txt`、`formal/sync/s15.sh` | sync_claude_json 594〜597 行、trust_cwd 638〜641 行、adopt_write_master 514〜517 行。同じフォルダの rename(2) なので、読み手は前の中身か新しい中身のどちらかを見る（書きかけは見ない）。fsync はしないので、電源断の後の中身までは言えない。ほかの関数が届かない理由は s15.sh の表に書いた（adopt は PER_ACCOUNT を飛ばした名前だけを移す、など） | |
| S16 | 有界検査（控えと違う値、控えが無いとき、リンク）、反例（既知: 控えと同じ値を本人が選んだとき） | model の生成の 135 通り。settings.json は{無い, JSON でない, model 無し, model が null, model が "", m-def, m-old, m-user}の 8 状態。控え（model-pin）は{無い, m-def, m-old}、カタログの既定は{無い, m-def, m-new}、settings.json の形は{ファイル, dotfiles へのリンク}。控えと違うか控えの無い、空でない文字列の model は書き換えなかった。リンクはリンクのまま残り、権限（640）と model 以外の値は変わらなかった。model を書いたのは 30 通りで、そのうち控えと同じ値（既知の場合）が 6 通り | `$ART/results-model.jsonl`、`formal/repro/S16-pin-indistinguishable.sh` | model_plan 354〜365 行、apply_model_plan、real_path。README「/model と effort」に、控えと同じモデルを選ぶと見分けられないと書いてある | 反例（既知）。`formal/repro/S16-pin-indistinguishable.sh` は終了コード 1。settings.json の model が m-old で控えも m-old のとき、カタログの既定が m-new に変わると、cam は model を m-new に書き換える |
| S17 | 有界検査（書く先がホームでないとき）、反例（ホームに .git があり、その下の git でないフォルダで起動したとき。仕様どおりの例外かは確認が要る） | trust.sh で `cam trust` を 7776 回走らせた。木は R/a/b/c（深さ3）で、各ノードの .git を{無し, フォルダ, ファイル}にした（81 通り）。ホームの位置は{木の外, R, R/a, R/a/b}、HOME の書き方は{/var/folders のままのパス, 物理パス}、cwd は 4 ノード全部、前もって信頼済みのフォルダは{無し, 大元だけ R/a, p1 だけ R/a/b/c}。期待値は cam の外で作った（cwd の物理パスから / まで上へたどり、.git で止めた範囲）。範囲が既に信頼済みのファイルは変えないこと、そうでないファイルには projects[書く先] の信頼だけを足すこと、ホームの信頼を新しく書かないこと、ログインしていない p3 に .claude.json を作らないことを見た。7776 回とも期待どおりだった。書いたのは 5910 回。cwd がホーム自身の 1458 回は何も書かない（cam のコメントと Claude Code の動きのとおり）。cwd はホームでないが、いちばん近い .git がホームにある 408 回も何も書かず、そのとき範囲は信頼済みにならない | `$ART/results-trust17.jsonl`、`formal/repro/S17-home-git-root.sh` | trust_cwd 600〜647 行。621 行の `[[ "$key" == "$home" ]] && return 0` が、書く先がホームのときに何も書かずに戻る。Claude Code が信頼を探す範囲（上へたどり、.git で止まる）は cam のコメント（Claude Code 2.1.332）に従った。Claude Code 本体の動きとは突き合わせていない | `formal/repro/S17-home-git-root.sh` は終了コード 1。~/.git があるとき ~/proj で `cam trust` を走らせても、大元にも ceo にも projects の鍵が増えず、範囲（~/proj、~）のどこも信頼済みにならない。ホームの信頼を書かないことと、範囲のどこかを信頼済みにすることは、この入力では両立しない |

#70 の後（2026-12-09）: 一番上がホームのときは起動したフォルダを書くようにした。trust.sh の期待値も同じに直し、`formal/repro/S17-home-git-root.sh` は終了コード 0 になった。上の行は #70 の前の判定。

## S7・S8 の値の比べ方

共通の項目の値は、次のとおり正規化してから比べた。cam の jq（topof、lmof、share_plan）は使わず、case.sh に別に書いた。

- /config の項目: 値が null のキーと、無いキーは同じとみなす
- projects[p].mcpServers: オブジェクトで空でないものだけを値とみなす。{}、null、無いことは同じとみなす
- githubRepoPaths: オブジェクトでなければ {} とみなし、値が null の鍵は無いものとみなす
- 外部 include の承認: hasClaudeMdExternalIncludesApproved が true のフォルダの集合

## 判定が落とせることの確かめ（変異試験）

`formal/sync/mutants.sh` は、cam の写しを1か所ずつ壊し、決めたケースで判定を流して、期待した性質で落ちることを見る。13 本の変異がどれも期待どおり落ちた。壊した写しは一時フォルダに置き、`CAM49_CAM` で渡す。

| 変異 | 壊し方 | 落ちた性質 |
|---|---|---|
| ledger-ignored | SYNC_PLAN が台帳を見ずに取り込む | S3 |
| no-adopt | SYNC_PLAN が取り込みを求めない | S2、S1 |
| no-trust-copy | sync_claude_json が信頼済みフォルダを写さない | S4 |
| mode-644 | sync_claude_json の chmod 600 を 644 にする | S15 |
| drop-unmanaged | sync_claude_json が numStartups を消す | S9 |
| share-keeps-old | SHARE_PLAN の pick が変えたファイルの値を選ばない | S7、S8 |
| always-write | sync_claude_json が中身が同じでも書く | S6（2回目は need が空で呼ばれないので S5 には出ない） |
| ledger-always-written | SYNC_PLAN が控えを毎回出す | S5 |
| model-overwrites-user | model_plan が控えと違う model を既定で書き換える | S16 |
| pa-linked | sync_profile が PER_ACCOUNT の名前にもリンクを張る | S14 |
| adopt-discards | adopt が重なった子を残さずに消す | S13 |
| trust-home | trust_cwd がホームにも書く | S17 |
| trust-home-skip | 一番上がホームのとき何も書かない（#70 の前の動き） | S17 |
| trust-no-git-stop | trust_cwd が .git で止まらない | S17 |

## 範囲と、確かめていないこと

- プロファイルは2つ（p1 と p2）で、起動するのは p1 だけ。3つ以上のプロファイルは試していない
- 共通の項目は、生成ごとに1つだけ動かした（theme、projects["/w/x"].mcpServers、githubRepoPaths.r、/w/x の外部 include の承認）。2つの項目が同時に変わる組み合わせは試していない
- S1・S7 は、ロックを取れた同期だけを見た。ロックを取れないときの動き（S2 の反例）と、書き込みの重なり（S10〜S12）は別の担当
- 変更時刻が同じときの勝ち負けは範囲外。秒単位でずらした
- Claude Code が githubRepoPaths や projects をオブジェクト以外の形で書くことがあるかは確かめていない（S7 の反例は、その形があったときの話）。#64 の後も、mcpServers がオブジェクトでない形は生成に入っていない
- links.sh は1回に1つの名前しか置いていない。同じ秒に2つの名前を adopt する組み合わせ（.cam-replaced/<時刻>/ が同じになる）は見ていない
- run.sh を `--quick` でなく通しで流したことはない。各スクリプトを別々に1回ずつ流し、`run.sh --quick` で数え直しただけ
- cam の実行回数は、親の目安（数千回）を超えた（cam sync 約 9700 回、cam trust 7776 回）
- .claude.json がリンク（dotfiles など）のとき、sync_claude_json の mv はリンクを実体のファイルに置き換えるように読める。コードを読んだだけで、試していない（担当の ID の外）

## 道具

- 本物の cam を偽の HOME で走らせる bash のループ（/bin/bash 3.2.57、jq 1.7.1-apple、macOS 27.0.1）。生成は `uv run python`（3.14.2、標準ライブラリだけ）
- 偽の HOME は mktemp -d の下に作る。PATH の先頭に偽の claude と security を置き、`command -v` で偽物を指すことを確かめる。CAM_TEST_KEYCHAIN・CAM_TEST_USAGE・CAM_TEST_API・CAM_TEST_PS・CAM_TEST_MANAGED_SETTINGS は無いパスを指す。偽物が呼ばれたら FAKE-CALLED で落とす（一度も呼ばれなかった）
- cam の関数を呼ぶとき（S6 の解析、S15、再現）は、末尾の `case "${1:-}" in` より前を一時ファイルに切り出し、偽の HOME を export したサブシェルで source する。source の直後に MASTER_JSON が偽の HOME を指すことを確かめる

## ファイル

| パス | 中身 |
|---|---|
| `formal/sync/run.sh` | 全部を流し直し、この表のとおりかを終了コードで返す（`--quick` は前回の結果を数え直すだけ） |
| `formal/sync/lib.sh` | 偽の HOME、本物の経路のふさぎ、スナップショット |
| `formal/sync/gen.py` | mcp・trust・top・lm・gh・ext・model のケースを出す |
| `formal/sync/case.sh` | 1ケースを走らせ、S1〜S9・S15・S16 を判定する |
| `formal/sync/sweep.sh` | gen.py の全ケースを case.sh に流す |
| `formal/sync/links.sh` | S13・S14 |
| `formal/sync/trust.sh` | S17 |
| `formal/sync/s15.sh` | S15 の書き込み箇所の一覧と順序、権限 |
| `formal/sync/mutants.sh` | 変異試験 |
| `formal/repro/S2-lockless-mcp-loss.sh` ほか `S5-*`、`S6-*`、`S7-*`、`S14-*`（3本）、`S16-*`、`S17-*` | 反例の再現。不具合ありで 1、直れば 0、準備の失敗で 2 |
