# S10 の判定（source して使う）。合図の記録から、~/.cam/.sync.lock の mkdir に成功してから、持っている cam が
# その名前を手放す（rmdir "$lock" か mv "$lock" …）のが終わるまでを「持っている」区間とし（TLA+ の Holding と同じく、
# 名前を手放すまでは got=1 で持っているつもりでいる）、2つ以上の cam の区間が重なったかを見る。記録の行は時刻順に並べ直して読む。
# 手放しを mv でも数えるのは、#77 で直した cam が pid を入れたまま mv で名前を変えてから消すため。変えた先（.sync.lock.rel.<pid>）の
# rm や rmdir は名前を手放した後なので数えない。直す前の cam の手放しは rmdir "$lock" なので、判定は前と同じになる。
# 合図に見えるのは cam の名前と最初の引数だけなので、パスは start の行の最初の引数で見る（mkdir・rmdir・mv はロックのパスが最初）。
# 待ちが1つでも打ち切られたら終了コード 2（中断）。
rcs=""
for f in "$GATE_DIR"/rc.*; do rcs+="${f##*/rc.}: 終了コード $(cat "$f")、"; done
rcs=${rcs%、}
echo "--- 合図の記録（時刻 秒）"; sort -n "$GATE_DIR/log"
echo "--- $rcs"
res=$(sort -n "$GATE_DIR/log" | awk -v lock="$HOME/.cam/.sync.lock" '
    $2 == "start" { arg[$3] = $4 }
    $2 == "end" {
        split($3, k, "."); id = k[1]; name = k[2]
        if (arg[$3] != lock) next
        if (name == "mkdir" && $4 == "rc=0") {
            h[id] = 1; n = 0; who = ""
            for (x in h) if (h[x]) { n++; who = who (who == "" ? "" : ",") x }
            if (n > m) m = n
            if (n >= 2) pairs = pairs " " who
        } else if ((name == "rmdir" || name == "mv") && h[id]) h[id] = 0
    }
    END { print (m + 0) "|" pairs }')
max=${res%%|*}; pairs=${res#*|}
echo "--- 同時にロックを持っていた cam の数の最大: $max"
# 待ちが打ち切られた回は、決めた順序で走っていないので、再現した・しないのどちらにも数えない（issue #76・#77）
if grep -q timeout "$GATE_DIR/log"; then
    v="中断: 待ちが打ち切られた（決めた順序にならなかった）。同時に持った cam は $max 個まで"
    echo "$v"; save_evidence "$EVIDENCE" "$v"; exit 2
fi
if [[ $max -ge 2 ]]; then
    v="反例: 2つの cam が同時に ~/.cam/.sync.lock を持った（S10）。重なった組:${pairs}。${rcs}"
    echo "$v"; save_evidence "$EVIDENCE" "$v"; exit 1
fi
v="再現しない: 同時に持った cam は $max 個まで"
echo "$v"; save_evidence "$EVIDENCE" "$v"; exit 0
