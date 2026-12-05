# S12 の再現の共通部分（source して使う）。cam が .claude.json を読んでから mv で置き換えるまでの間に、
# Claude Code の役のハーネスが同じファイルへ書く。Claude Code 本体は走らせていない（書き方は Claude Code と同じく、
# 一時ファイルに書いて mv で置き換える。Claude Code のロックは cam が取らないので、ここでも取らない）。
# ハーネスが書くのは4種類の値: cam が扱わないキー（numStartups、oauthAccount）、そのファイルで足した MCP（mcpServers.added）、
# 信頼したフォルダ（projects["/tmp/s12-trusted"]）、共通の項目（theme。許可リストにある）。
# s12_write <ファイル> : 4種類を書く
s12_write() {
    local f="$1"
    jq '.numStartups = 7 | .oauthAccount = {"emailAddress":"s12@example.invalid"}
        | .mcpServers.added = {"type":"http","url":"https://added"}
        | .projects["/tmp/s12-trusted"].hasTrustDialogAccepted = true
        | .theme = "dark"' "$f" >"$f.harness" && /bin/mv "$f.harness" "$f"
}
# s12_check <ファイル> : 4種類のうち残っているものを「名前=あり/なし」で出す
s12_check() {
    jq -r '"cam が扱わないキー=\(if .numStartups == 7 and .oauthAccount.emailAddress == "s12@example.invalid" then "あり" else "なし" end) MCP=\(if .mcpServers.added then "あり" else "なし" end) 信頼=\(if .projects["/tmp/s12-trusted"].hasTrustDialogAccepted then "あり" else "なし" end) 共通の項目=\(if .theme == "dark" then "あり" else "なし" end)"' "$1"
}
# s12_wait_and_write <鍵> <ファイル> : cam が鍵の呼び出しに来るまで待ち、ファイルへ書いてから cam を進める
s12_wait_and_write() {
    local k="$1" f="$2" i
    for ((i = 0; i < 200; i++)); do [[ -e "$GATE_DIR/start.$k" ]] && break; sleep 0.05; done
    [[ -e "$GATE_DIR/start.$k" ]] || { echo "中断: cam が $k に来なかった"; return 2; }
    s12_write "$f"
    echo "$(/usr/bin/perl -MTime::HiRes=time -e 'printf "%.3f", time') harness Claude Code の役が $f に4種類の値を書いた" >>"$GATE_DIR/log"
    echo "$(/usr/bin/perl -MTime::HiRes=time -e 'printf "%.3f", time') harness 書いた直後の中身: $(s12_check "$f")" >>"$GATE_DIR/log"
    : >"$GATE_DIR/harness.done"
}
