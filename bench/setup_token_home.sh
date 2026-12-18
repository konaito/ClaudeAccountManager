# bench/*.sh が bench/fake_home.sh の後に読み込む。make_fake_home で作った一時 HOME $H を、本物と同じく
# setup-token（issue #95）のコマンドの形にする（issue #101）。
# - setup-token の目印（~/.cam/setup-token/<名前>。発行日、登録日、アカウントの UUID）を写す
# - statusline の控え（~/.cam/statusline と ~/.claude/state/statusline の *.json）を、中のパスを $H に置き換えて写し、
#   mtime もそろえる。控えが指す会話の記録（transcript_path）は、空の実体を同じ mtime で作る
# - PATH の先頭に偽の security を置く。起動用コマンドが読む setup-token の項目には形の合う偽のトークンを返し、
#   ほかの項目は「無い」（終了コード 44）にする。本物の Keychain は読まない
# 使う前に SRC、H、tmp を決めておく。偽の security は $tmp/fakebin に置くので、呼んだ側で PATH に $tmp/fakebin を足す。
add_setup_token_shape() {
    local f d rel
    mkdir -p "$H/.cam/setup-token"
    for f in "$SRC/.cam/setup-token"/*; do
        [[ -f "$f" && -e "$H/.cam/bin/${f##*/}" ]] && cp "$f" "$H/.cam/setup-token/"
    done
    for d in "$SRC/.cam/statusline" "$SRC/.claude/state/statusline"; do
        [[ -d "$d" ]] || continue
        rel=${d#"$SRC"/}
        rm -rf "${H:?}/$rel"
        mkdir -p "$H/$rel"
        SRC="$SRC" H="$H" perl -e '
            use File::Path qw(make_path);
            my ($src, $h, $from, $to) = ($ENV{SRC}, $ENV{H}, @ARGV);
            opendir(my $dh, $from) or die;
            for my $b (readdir $dh) {
                next unless $b =~ /\.json\z/ && -f "$from/$b";
                open(my $in, "<", "$from/$b") or next; local $/; my $s = <$in>; close $in;
                my @st = stat("$from/$b");
                my ($t) = $s =~ /"transcript_path":"([^"]*)"/;
                $s =~ s/\Q$src\E\//$h\//g;
                open(my $out, ">", "$to/$b") or die; print $out $s; close $out;
                utime($st[8], $st[9], "$to/$b");
                if (defined $t && index($t, "$src/.cam/profiles/") == 0 && -f $t) {
                    my $nt = $h . substr($t, length $src);
                    next if -e $nt;
                    (my $dir = $nt) =~ s{/[^/]*\z}{};
                    make_path($dir);
                    open(my $o2, ">", $nt) or next; close $o2;
                    my @ts = stat($t); utime($ts[8], $ts[9], $nt);
                }
            }' "$d" "$H/$rel"
    done
    mkdir -p "$tmp/fakebin"
    cat >"$tmp/fakebin/security" <<'EOF'
#!/bin/sh
# cam-bench-fake
case " $* " in
    *" -s cam-setup-token "*) echo "sk-ant-""oat01-FAKEbenchTOKEN_0123456789abcdefghijklmnop"; exit 0 ;;
esac
exit 44
EOF
    chmod +x "$tmp/fakebin/security"
}
