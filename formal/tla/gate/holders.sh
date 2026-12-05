# S10 の判定（source して使う）。合図の記録から、mkdir に成功してから、持っている cam の次の rmdir（227行）が終わるまでを
# 「持っている」区間とし（TLA+ の Holding と同じく、解放の rmdir が済むまでは got=1 で持っているつもりでいる）、
# 2つの cam の区間が重なったかを見る。記録の行は時刻順に並べ直して読む。
rcA=$(cat "$GATE_DIR/rc.A"); rcB=$(cat "$GATE_DIR/rc.B")
echo "--- 合図の記録（時刻 秒）"; sort -n "$GATE_DIR/log"
echo "--- A: 終了コード ${rcA}、B: 終了コード ${rcB}"
grep -q timeout "$GATE_DIR/log" && echo "注意: 待ちが打ち切られた（決めた順序にならなかった）"
max=$(sort -n "$GATE_DIR/log" | awk '
    # 鍵は <ID>.<名前>.<回数>。mkdir の end rc=0 で持ち始め、その後の最初の rmdir の end で手放す（成否によらない）
    $2 == "end" && $4 == "rc=0" { split($3, k, "."); if (k[2] == "mkdir") { h[k[1]] = 1; n = 0; for (x in h) n += h[x]; if (n > m) m = n } }
    $2 == "end" { split($3, k, "."); if (k[2] == "rmdir" && h[k[1]]) h[k[1]] = 0 }
    END { print m + 0 }')
echo "--- 同時にロックを持っていた cam の数の最大: $max"
if [[ $max -ge 2 ]]; then
    v="反例: 2つの cam が同時に ~/.cam/.sync.lock を持った（S10）。A の終了コード ${rcA}、B の終了コード ${rcB}"
    echo "$v"; save_evidence "$EVIDENCE" "$v"; exit 1
fi
v="再現しない: 同時に持った cam は $max 個まで"
echo "$v"; save_evidence "$EVIDENCE" "$v"; exit 0
