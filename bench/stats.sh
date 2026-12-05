# bench/*.sh が読み込む。時間の取り方と、中央値と範囲のまとめ方（issue #47）。
# 壁時計の時間は、負荷の高い機械では待ち時間でふくらむ。CPU の時間（user と sys）は待ちを含まないので、両方を出す。
# 使う前に tmp（一時ディレクトリ）を決めておく。
now() { perl -MTime::HiRes=time -e 'printf "%.0f\n", time*1000'; }
# cpu_mark と cpu_ms。cpu_mark を呼んだ（サブ）シェルが待ち終えた子と孫の CPU 時間（user＋sys）の合計を、cpu_ms がミリ秒で出す。
# $(run ...) の中の run で cpu_mark を呼ぶと、その run の分だけになる（fork した子の数え始めは 0）。時刻を取る perl の分も含む。
# cpu_mark は $(...) の外で直に呼ぶ（$(...) の中で times を呼ぶと、別のサブシェルの値 0 になる）。
# macOS の /bin/bash（3.2）の times は 10ms 刻み。
cpu_mark() { times >"$tmp/times"; }
cpu_ms() {
    awk 'NR == 2 { t = 0; for (i = 1; i <= 2; i++) { split($i, p, "m"); sub("s", "", p[2]); t += p[1] * 60 + p[2] } printf "%.0f\n", t * 1000 }' "$tmp/times"
}
# med_range。標準入力の数（1行に1つ）の回数、中央値、範囲を1行で出す
med_range() {
    sort -n | awk '{a[NR] = $1}
        END {m = NR % 2 ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2
             printf "%d回 中央値 %s ms（%s〜%s ms）\n", NR, m, a[1], a[NR]}'
}
