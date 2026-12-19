# cam others（issue #105）の試験と menubar/preview.sh が使う、偽の codex・agy・grok。
# others_fakes <置き場> <フィクスチャのディレクトリ> <呼ばれた記録のファイル>
#   codex: 標準入力の JSON-RPC を読み、id 1 には決まった応答、id 2 には <フィクスチャ>/codex の中身を返す。
#          <フィクスチャ>/codex.mode が exit なら id 2 に答えずに終わり、hang なら答えずに30秒待つ
#   agy・grok: <フィクスチャ>/<名前>.sleep 秒待ち、<名前>.out を標準出力、<名前>.err を標準エラーに出し、
#          <名前>.rc（無ければ 0）で終わる
# どれも1行目の次に目印「# cam-others-fake」を置き、呼ばれた引数を記録のファイルに1行ずつ残す。
others_fakes() {
    local dir="$1" fx="$2" calls="$3" n
    mkdir -p "$dir"
    cat >"$dir/codex" <<EOF
#!/bin/bash
# cam-others-fake
echo "codex \$*" >>"$calls"
mode=\$(cat "$fx/codex.mode" 2>/dev/null || echo reply)
while IFS= read -r line; do
    case "\$line" in
        *'"id":1'*) echo '{"id":1,"result":{"userAgent":"cam-others-fake"}}' ;;
        *'"id":2'*)
            case "\$mode" in
                exit) exit 0 ;;
                hang) sleep 30 ;;
                *) cat "$fx/codex" ;;
            esac ;;
    esac
done
EOF
    for n in agy grok; do
        cat >"$dir/$n" <<EOF
#!/bin/bash
# cam-others-fake
echo "$n \$*" >>"$calls"
[[ -f "$fx/$n.sleep" ]] && sleep "\$(cat "$fx/$n.sleep")"
[[ -f "$fx/$n.out" ]] && cat "$fx/$n.out"
[[ -f "$fx/$n.err" ]] && cat "$fx/$n.err" >&2
exit "\$(cat "$fx/$n.rc" 2>/dev/null || echo 0)"
EOF
    done
    chmod +x "$dir/codex" "$dir/agy" "$dir/grok"
}
