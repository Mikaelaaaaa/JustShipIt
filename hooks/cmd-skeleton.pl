#!/usr/bin/env perl
# 讀 stdin 的 Bash 指令，印出「真的會執行的部分」（指令骨架）。hooks/_lib.sh 的 cmd_skeleton 呼叫它。
#   單、雙引號字串換成空字串，但不含空白也不含 | & ; < > ( ) 的（"main"、'--force'）去掉引號保留內容，
#   因為那是被引號包住的參數，不是一段文字；含這些字元的值去掉引號就會被後面的 hook 當成運算子或重導向；
#   整個字只由空引號組成時（-C ''）留一個 '' 或 ""，不讓字消失；
#   heredoc 本體移除，但餵給直譯器（bash、sh、psql、ssh 等）的本體會被執行，整段保留；沒加引號的 delimiter 其本體內的 $(…) 也會執行，一併保留；
#   例外（字串裡的內容真的會執行，遞迴處理）：bash|sh|zsh|dash|ksh（可帶任意旗標）-c [旗標] <字串>、eval [--] <字串>、env -S <字串>、雙引號內的 $(…) 與反引號；
#   這三種命令後面的字串不加引號、空白用反斜線跳脫（bash -c git\ push）時也一樣；
#   $'…' 原樣保留；例外是上面那三種命令的字串（解開跳脫後照會執行的文字處理），與解開後是單一個字的（$'git' 印 git）。
#   遞迴超過 MAX_DEPTH 層就把該段原樣留下：寧可誤擋，不放行。
use strict;
use warnings;
use FindBin;

require "$FindBin::Bin/cmd-lex.pl";    # skip_dq、paren_body

use constant MAX_DEPTH => 3;
use constant MAX_BYTES => 32768;
my $SQ = "'";
# eval and env -S run their string joined with the words after it. Before -S, env takes only its own options and NAME=value
# words, so the -S of env A=1 git log -S is not env's.
my $ENV_VALUE = qr/(?:'[^']*'|\$\([^()]*\)|[^\s'])++/;
my $JOINS_WORDS = qr/(?:\beval(?:\s+--)?\s+|(?<![\w.-])env(?:[ \t]+(?:-[uPC][ \t]+|(?!-\w*S|--split-string)-|[A-Za-z_]\w*\+?=)$ENV_VALUE?)*+[ \t]+(?:-\w*S|--split-string)[ \t=]*)$/;
# A shell option before or after -c; a group that ends in o or O takes the next word (-euo pipefail, -O extglob). The string is the first
# word after -c that is no option.
my $SHELL_OPT = qr/(?:[-+]\w*[oO]\s+\w+|[-+]\S+)/;
my $RUNS_STRING = qr/(?:\b(?:bash|sh|zsh|dash|ksh)(?:\s+$SHELL_OPT)*?\s+-\w*c\w*(?:\s+$SHELL_OPT)*\s+$|$JOINS_WORDS)/;
# The word being built is a directory the commit gate reads (after cd, chdir or pushd, or the value of git -C, --git-dir,
# --work-tree): there \<letter> keeps its backslash so the gate can tell the path is not literal.
my $DIR_ARG = qr/(?:(?<![^\s;&|(!{])(?:cd|chdir|pushd)(?:\s+-[PLeqs@]+)*(?:\s+--)?|(?<!\S)(?:-C|--git-dir|--work-tree))\s+[^\s;&|()]*\z|(?<!\S)--(?:git-dir|work-tree)=[^\s;&|()]*\z/;
my $EXECUTOR = qr/\b(?:bash|sh|zsh|dash|ksh|eval|source|psql|mysql|sqlite3|ssh|python[0-9]?|node|perl|ruby)\b/;
# --subshells: the executed parts of strings and heredoc bodies stay wrapped as $(…) instead of being spread out as
# outer segments, so a cd inside them is not read as a cd of the outer shell (hooks/security-guard.sh, git targets).
# --keep-operators: a quoted value with | & ; < > ( ) keeps its text instead of becoming empty quotes. For checks that
# only look for words and never split on operators (opsx-grant-gate: is the URL localhost).
# --shell-only: only what the shell itself runs. Comments, heredoc bodies fed to a program that is no shell (python, psql),
# arithmetic and [[ ]] are dropped, and a quoted or escaped * ? [ becomes _, so every > & ( and wildcard left is the
# shell's own. For checks that deny on one of those characters.
my %OPTS = map { $_ => 1 } @ARGV;
die "cmd-skeleton.pl: the options are --subshells, --keep-operators and --shell-only, got: @ARGV\n" if grep { !/^--(?:subshells|keep-operators|shell-only)$/ } @ARGV;
my $SUBSHELLS = $OPTS{'--subshells'};
my $SHELL_ONLY = $OPTS{'--shell-only'};
my $SHELL = qr/(?:^|[\s;&|()])(?:[^\s;&|()]*\/)?(?:bash|sh|zsh|dash|ksh|eval|source|ssh)(?=[\s;&|()<>]|$)/;
my $OPERATOR = $OPTS{'--keep-operators'} ? qr/(?!)/ : qr/[|&;<>()]/;

sub inline {
    my ($s) = @_;
    return $SUBSHELLS ? "\$($s)" : " ; $s ; ";
}

# Quoted or escaped text as it goes into the skeleton
sub literal {
    my ($s) = @_;
    $s =~ tr/*?[/_/ if $SHELL_ONLY;
    return $s;
}

# --shell-only: ((…)), $((…)) and [[ … ]] without their text. Two words in a row are a command, not arithmetic, so
# ((git commit) & (git add)), which is two subshells, stays.
sub drop_tests {
    my ($s) = @_;
    $s =~ s/\$?\(\(((?:[^()]|\([^()]*\))*+)\)\)/my ($all, $inner) = ($&, $1); $inner =~ m![\w\]}]\s+[\w\$]! ? $all : '0'/ge;
    $s =~ s/(?:^|[;&|({\n]|\b(?:if|elif|while|until|then|do|else)\s|!\s)\s*\K\[\[\s[^;\n]*?\s\]\](?=[\s;&|)]|$)/true/g;
    return $s;
}

# 雙引號字串或沒加引號的 heredoc 本體內真的會執行的部分：$(…) 與反引號
sub substitutions {
    my ($body) = @_;
    my @subs;
    my $i = 0;
    while ($i < length $body) {
        my $c = substr $body, $i, 1;
        if ($c eq '\\') { $i += 2; next }
        if ($c eq '$' && substr($body, $i + 1, 1) eq '(') {
            my ($inner, $end) = paren_body($body, $i);
            push @subs, $inner;
            $i = $end + 1;
            next;
        }
        if ($c eq '`') {
            my $end = index $body, '`', $i + 1;
            $end = length $body if $end < 0;
            push @subs, substr($body, $i + 1, $end - $i - 1);
            $i = $end + 1;
            next;
        }
        $i++;
    }
    return @subs;
}

# 一段 heredoc 換成什麼：本體餵給直譯器就整段保留，否則移除；沒加引號的 delimiter 要把本體內的 $(…) 留下
sub heredoc {
    my ($lead, $prefix, $opener, $quote, $body, $depth) = @_;
    return "$lead$prefix$opener\n$body\n" if "$prefix$opener" =~ ($SHELL_ONLY ? $SHELL : $EXECUTOR);
    my $subs = join '', map { inline(skeleton($_, $depth + 1)) } $quote eq '' ? substitutions($body) : ();
    # with --subshells the $(…) goes on the opener line: alone on the next line it would be read as a command word
    return $SUBSHELLS ? "$lead$prefix$opener $subs\n" : "$lead$prefix$opener\n$subs";
}

# For the ( at $from and every ( after it that closes first, where it closes, in %$match; -1 for each that never
# closes. Quotes and escapes are skipped as code_mask skips them, and # is plain text: bash reads (( and $(( as
# arithmetic first, with no comments, and only falls back to subshells when the inner ) is not followed by another ).
# Each scan stops where the ( at $from closes and records every pair inside it, so a later (( inside that range is
# already answered and the scans never overlap.
sub paren_match {
    my ($s, $from, $match) = @_;
    my ($n, $j, @st) = (length $s, $from);
    while ($j < $n) {
        my $c = substr $s, $j, 1;
        if ($c eq '\\') { $j += 2; next }
        if ($c eq '$' && substr($s, $j + 1, 1) eq $SQ) {
            $j += 2;
            $j += substr($s, $j, 1) eq '\\' ? 2 : 1 while $j < $n && substr($s, $j, 1) ne $SQ;
        } elsif ($c eq $SQ) {
            my $e = index $s, $SQ, $j + 1;
            $j = $e < 0 ? $n : $e;
        } elsif ($c eq '"') {
            $j = skip_dq($s, $j);
        } elsif ($c eq '(') {
            push @st, $j;
        } elsif ($c eq ')' && @st) {
            $match->{ pop @st } = $j;
            return unless @st;
        }
        $j++;
    }
    $match->{$_} = -1 for @st;
}

# Whether the (( whose first ( is at $i is arithmetic: the inner ( closes, and right before another )
sub is_arith {
    my ($s, $i, $match) = @_;
    paren_match($s, $i + 1, $match) unless exists $match->{ $i + 1 };
    my $close = $match->{ $i + 1 };
    return $close >= 0 && substr($s, $close + 1, 1) eq ')';
}

# 一次走過整串，回傳等長的字串：第 i 個字元是 '1' 表示 $s 的第 i 個位置在 shell 眼中是一般的指令文字，
# 'c' 表示在註解裡，'0' 表示在引號（含 $'…'，裡面的 \' 是字面引號）裡，或是被反斜線跳脫的字元。線性，heredoc 開頭一個一個查表。
# In list context it also returns a second string of the same length with 'e' where the text sits directly inside
# arithmetic or ${…}, where << is a shift or plain text and never opens a heredoc.
sub code_mask {
    my ($s) = @_;
    my $n = length $s;
    my $mask = '1' x $n;
    my $exp = '0' x $n;
    my $i = 0;
    # whether the character before $i, as the shell reads it, ends a word: bash drops \<newline> before it reads #,
    # and an escaped blank or operator is part of the word, so x\<newline>#y and a\ #b keep their #
    my $word_start = 1;
    # The expansions still open at $i, innermost last. Bash opens no comment directly inside 'a' (((…)) in command
    # position), 'A' ($((…))), 'p' (a parenthesis inside arithmetic) or 'b' (${…}), and one that is never closed runs to
    # the end of the input. Inside 'c' ($(…), <(…), >(…)), 'q' (a parenthesis inside one) and 't' (`…`) comments work as
    # at the top. After the close of 'A', 'c' and 't' the word goes on, so a # there is text; after 'a' and a plain
    # subshell it starts a new word, and so does the text right after an opening backtick.
    # These frames follow bash only roughly, so a word-start # inside any of them whose rest of line holds a quote, a
    # backtick or << sets $raw: read as code where bash reads a comment, that character would hide the lines after it,
    # and the caller hands the guards the whole command followed by its skeleton (design D16, D17). A comment inside `…`
    # that bash ends at the closing backtick is one of these, so it is not cut there: the closing backtick is on its line.
    # shortcut: a case pattern's ) closes $(…) early, which $raw turns into over-blocking; count case and esac if a real command needs that comment
    # shortcut: paren_match reads # as text, so a quote in a comment inside $(…) inside $((…)) can make it two subshells, which $raw turns into over-blocking; skip comments inside $( in paren_match if a real command needs that
    my (@open, %match);
    my ($ticks, $raw, $clean_to) = (0, 0, -1);
    while ($i < $n) {
        my $c = substr $s, $i, 1;
        # The backtick count is wrong when a shell-fed heredoc body with an odd number of backticks stays in the text: the
        # next real closing backtick is then read as an opening one, and a # right after it would hide the rest of the line.
        if ($c eq '#' && $word_start && $i && substr($s, $i - 1, 1) eq '`') { $raw = 1; last }
        if ($c eq '#' && $word_start && @open && $i > $clean_to) {
            my $nl = index $s, "\n", $i;
            $nl = $n if $nl < 0;
            if (substr($s, $i, $nl - $i) =~ /['"`]|<</) { $raw = 1; last }
            $clean_to = $nl;    # each line is scanned once, so the check stays linear
        }
        if ($c eq '\\') {
            substr($mask, $i + 1, 1) = '0' if $i + 1 < $n;
            $word_start = 0 unless substr($s, $i + 1, 1) eq "\n";
            $i += 2;
            next;
        }
        my ($end, $mark) = (undef, '0');
        if ($c eq '$' && substr($s, $i + 1, 1) eq $SQ) {
            $end = $i + 2;
            $end += substr($s, $end, 1) eq '\\' ? 2 : 1 while $end < $n && substr($s, $end, 1) ne $SQ;
        } elsif ($c eq $SQ) {
            $end = index $s, $SQ, $i + 1;
        } elsif ($c eq '"') {
            $end = skip_dq($s, $i);
        } elsif ($c eq '#' && $word_start && (!@open || $open[-1] =~ /[cqt]/)) {
            ($end, $mark) = (index($s, "\n", $i), 'c');
        } else {
            my $top = @open ? $open[-1] : '';
            my $in_arith = $top =~ /[aAp]/;
            my $two = substr $s, $i, 2;
            substr($exp, $i, 1) = 'e' if $in_arith || $top eq 'b';
            if ($two eq '$$') {    # the PID: $${ and $$( open nothing
                ($word_start, $i) = (0, $i + 2);
                next;
            }
            if ($two eq '${') {
                push @open, 'b';
                ($word_start, $i) = (0, $i + 2);
                next;
            }
            if ($two eq '$(' && substr($s, $i + 2, 1) eq '(' && is_arith($s, $i + 1, \%match)) {
                push @open, 'A';
                ($word_start, $i) = (0, $i + 3);
                next;
            }
            if ($two eq '$(' || ($two =~ /^[<>]\($/ && !$in_arith && $top ne 'b')) {
                push @open, 'c';
                ($word_start, $i) = (1, $i + 2);
                next;
            }
            # for(( and if(( are arithmetic too, so the (( need not start a word
            if ($two eq '((' && !$in_arith && $top ne 'b' && is_arith($s, $i, \%match)) {
                push @open, 'a';
                ($word_start, $i) = (0, $i + 2);
                next;
            }
            my $after = $c =~ /[\s;&|()<>]/;
            if ($c eq '`') {
                if ($ticks) { pop @open while $open[-1] ne 't'; pop @open; $ticks-- }
                else { push @open, 't'; $ticks++; $after = 1 }    # the text after the opening backtick is a command
            } elsif ($in_arith && $c eq '(') {
                push @open, 'p';
            } elsif ($c eq '(' && ($top eq 'c' || $top eq 'q')) {
                push @open, 'q';
            } elsif ($c eq ')' && $top =~ /[pqc]/) {
                pop @open;
                $after = 0 if $top eq 'c';    # $(…) and <(…) end inside a word; a subshell ends a command
            } elsif ($top =~ /[aA]/ && $c eq ')' && substr($s, $i + 1, 1) eq ')') {
                pop @open;
                ($word_start, $i) = ($top eq 'a', $i + 2);
                next;
            } elsif ($top eq 'b' && $c eq '}') {
                pop @open;
            }
            $word_start = $after;
            $i++;
            next;
        }
        $end = $n - 1 if $end < 0 || $end >= $n;    # 沒結尾的引號或註解一路到尾
        substr($mask, $i, $end - $i + 1) = $mark x ($end - $i + 1);
        $word_start = $mark eq 'c';    # a comment ends at its newline; a quote ends inside a word
        $i = $end + 1;
    }
    return wantarray ? ($mask, $exp, $raw) : $mask;
}

# heredoc 的分隔字照 bash：整個字去掉引號與反斜線之後的樣子（'E'F、E\OF 都是 EF 與 EOF，EOF-X 就是 EOF-X）
sub unquote_word {
    my ($w) = @_;
    my ($out, $i) = ('', 0);
    while ($i < length $w) {
        my $c = substr $w, $i, 1;
        if ($c eq '\\') { $out .= substr($w, $i + 1, 1); $i += 2; next }
        if ($c eq '$' && substr($w, $i + 1, 1) =~ /^[\x27"]$/) { $i++; next }   # $'EOF'、$"EOF"：$ 不算分隔字的一部分
        if ($c eq $SQ || $c eq '"') {
            my $end = index $w, $c, $i + 1;
            $end = length $w if $end < 0;
            $out .= substr $w, $i + 1, $end - $i - 1;
            $i = $end + 1;
            next;
        }
        $out .= $c;
        $i++;
    }
    return $out;
}

my $HEREDOC_WORD = qr/(?>(?:\$?'[^']*'|\$?"[^"]*"|[^\s;&|<>()\\'"]|\\.)+)/;

sub trim_blank {
    my ($t) = @_;
    $t =~ s/\A[ \t]+//;
    my $e = length $t;
    $e-- while $e && substr($t, $e - 1, 1) =~ /[ \t]/;    # a loop, not s/[ \t]+\z//, which backtracks over every blank run
    return substr $t, 0, $e;
}

# Every line that follows a newline, filed under its text without leading and trailing blanks, starts in order
sub line_index {
    my ($s) = @_;
    my %lines;
    my $p = index $s, "\n";
    while ($p >= 0) {
        my $next = index $s, "\n", $p + 1;
        push @{ $lines{ trim_blank(substr $s, $p + 1, ($next < 0 ? length $s : $next) - $p - 1) } }, $p + 1;
        $p = $next;
    }
    return \%lines;
}

# The body of a heredoc whose opener line ends at $nl, and where the text after its end line starts; () when no
# line closes it. The end line is the first line from $nl + 1 on that is the delimiter between blanks, so a line
# right after the opener closes an empty body. Openers come in order, so each delimiter keeps a pointer into its
# lines that only moves forward.
sub heredoc_end {
    my ($s, $lines, $next, $delim, $nl) = @_;
    if ($delim =~ /\n/) {    # a quoted delimiter that spans lines cannot be found line by line
        return () unless substr($s, $nl + 1) =~ /\A(?:(.*?)\n)??[ \t]*\Q$delim\E[ \t]*(?:\n|\z)/s;
        return ($1 // '', $nl + 1 + $+[0]);
    }
    my $list = $lines->{ trim_blank($delim) } or return ();
    my $k = $next->{$delim} // 0;
    while ($k < @$list) {
        my $p = $list->[$k];
        my $e = index $s, "\n", $p;
        $e = length $s if $e < 0;
        last if $p >= $nl + 1 && substr($s, $p, $e - $p) =~ /\A[ \t]*\Q$delim\E[ \t]*\z/;
        $k++;
    }
    $next->{$delim} = $k;
    return () if $k >= @$list;
    my $p = $list->[$k];
    my $e = index $s, "\n", $p;
    return ($p == $nl + 1 ? '' : substr($s, $nl + 1, $p - $nl - 2), $e < 0 ? length $s : $e + 1);
}

# $(( 1<<2 )) 與 (( y = 1<<2 )) 的 << 是位移：同一行前面有程式碼位置、還沒閉合的 (( 就不是 heredoc。
# 回傳同一行到 $upto 為止最左邊還沒閉合的 (( 的位置，沒有就 -1。(( 之後只認一般字元與一層括號；
# 同一個深度的候選只留最左邊的，所以一行只要往前掃一次。$st 記這一行掃到哪裡
# shortcut: 只看同一行、(( 裡最多一層括號，巢狀更深或算術跨行時改成數括號
sub arith_open {
    my ($s, $st, $ls, $upto) = @_;
    @$st{qw(line at flat nested)} = ($ls, $ls, -1, -1) if $st->{line} != $ls;
    while ($st->{at} < $upto) {
        my $k = $st->{at}++;
        my $c = substr $s, $k, 1;
        if ($c eq '(') {
            @$st{qw(nested flat)} = ($st->{flat}, $k > $ls && substr($s, $k - 1, 1) eq '(' ? $k - 1 : -1);
        } elsif ($c eq ')') {
            @$st{qw(flat nested)} = ($st->{nested}, -1);
        }
    }
    my @open = grep { $_ >= 0 } @$st{qw(flat nested)};
    return @open ? (sort { $a <=> $b } @open)[0] : -1;
}

# 由左到右把每一段 heredoc 換成 heredoc() 的結果；只認 in_code 的開頭（引號、註解、跳脫內的不算）。
# 開頭沒有結尾行的原樣留下，繼續找後面的
sub strip_heredocs {
    my ($s, $depth) = @_;
    my ($out, $copied, $nl, $ls) = ('', 0, -1, 0);
    my ($mask, $exp) = code_mask($s);
    my ($lines, %next, %arith) = (line_index($s));
    $arith{line} = -1;
    while ($s =~ /(?<!<)<<-?[ \t]*($HEREDOC_WORD)/g) {
        my ($start, $opener_end, $word) = ($-[0], $+[0], $1);
        if ($nl < $opener_end) {
            $nl = index $s, "\n", $opener_end;
            last if $nl < 0;    # no newline after this opener, so none after the later ones either
            $ls = rindex($s, "\n", $start - 1) + 1;
        }
        # an unclosed ${ or (( in a heredoc body above leaves the text after it marked 'e'; bash reads no expansion
        # there, but keeping that body is the safe side
        next unless substr($mask, $start, 1) eq '1' && substr($exp, $start, 1) ne 'e';
        my $arith_at = arith_open($s, \%arith, $ls, $start);
        next if $arith_at >= 0 && substr($mask, $arith_at, 1) eq '1';
        # $'…\x41…' 的跳脫 bash 會展開，這裡不展開：算不準分隔字就不剝本體（fail-closed）
        next if $word =~ /\$['"]/ && $word =~ /\\/;
        my ($body, $after) = heredoc_end($s, $lines, \%next, unquote_word($word), $nl);
        next unless defined $body;
        $out .= substr($s, $copied, $ls - $copied);
        $out .= heredoc('', substr($s, $ls, $start - $ls), substr($s, $start, $nl - $start), $word =~ /[\x27"\\]/ ? $SQ : '', $body, $depth);
        $copied = $after;
        pos($s) = $copied;
    }
    return $out . substr($s, $copied);
}

# Whether the text ends where bash -c, eval or env -S takes the string it runs. Reads only the last 256 characters:
# a scan of the whole output at every quote would be quadratic.
sub runs_string { return substr($_[0], -256) =~ $RUNS_STRING }

# What to print for the string $body that ends right before $s[$i], and where to read on. $out ends where the string is
# taken. eval and env -S run the string together with the words up to the next operator.
sub run_text {
    my ($out, $body, $s, $i, $mask, $depth) = @_;
    my $end = $i;
    if (substr($out, -256) =~ $JOINS_WORDS) {
        for (; $end < length $s && substr($mask, $end, 1) ne 'c'; $end++) {
            my $c = substr $s, $end, 1;
            next if substr($mask, $end, 1) ne '1' || $c !~ /[;&|()\n]/;
            last unless $c eq '&' && (substr($s, $end - 1, 1) =~ /[<>]/ || substr($s, $end + 1, 1) eq '>');
        }
    }
    return (inline(skeleton($body . substr($s, $i, $end - $i), $depth + 1)), $end);
}

# The text of $'…' after bash decodes its escapes (\n, \t, \xHH, \uHHHH as UTF-8, octal, \cX, \' …), cut at a NUL as bash
# cuts the string there; an escape bash does not know keeps its backslash. cmdsegments.py ansi_c uses the same table.
my %ANSI_C = (n => "\n", t => "\t", r => "\r", a => "\a", b => "\b", e => "\e", E => "\e", f => "\f", v => "\x0b", '\\' => '\\', $SQ => $SQ, '"' => '"', '?' => '?');
sub ansi_c_escape {
    my ($e) = @_;
    return chr hex substr $e, 1 if $e =~ /^x./;
    if ($e =~ /^[uU]./) {
        my $n = hex substr $e, 1;
        return '?' if $n >= 0x110000 || ($n >= 0xD800 && $n < 0xE000);
        my $char = chr $n;
        utf8::encode($char);
        return $char;
    }
    return chr(oct($e) & 0xFF) if $e =~ /^[0-7]/;
    return chr(ord(substr $e, 1) & 0x1F) if $e =~ /^c./s;
    return exists $ANSI_C{$e} ? $ANSI_C{$e} : "\\$e";
}
sub ansi_c {
    my ($body) = @_;
    $body =~ s/\\(x[0-9A-Fa-f]{1,2}|u[0-9A-Fa-f]{1,4}|U[0-9A-Fa-f]{1,8}|[0-7]{1,3}|c.|.)/ansi_c_escape($1)/gse;
    $body =~ s/\0.*//s;
    return $body;
}

# git\ push: a shell word with a blank escaped outside quotes
sub has_escaped_blank {
    my ($w) = @_;
    $w =~ s/'[^']*'|"[^"]*"//g;
    return $w =~ /\\[ \t]/;
}

our $NO_RAW = 0;
sub with_raw {
    my ($orig, $depth) = @_;
    local $NO_RAW = 1;
    return $orig . "\n" . skeleton($orig, $depth);
}

sub skeleton {
    my ($s, $depth) = @_;
    return $s if $depth > MAX_DEPTH;
    my $orig = $s;
    # code_mask's $raw: a # it cannot place. The raw text keeps every line such a # might hide, and the skeleton
    # after it keeps the command names that quotes and escapes split (git c\ommit), so the guards read both.
    return with_raw($orig, $depth) if !$NO_RAW && (code_mask($s))[2];
    $s = strip_heredocs($s, $depth);
    my ($out, $i, $n) = ('', 0, length $s);
    my ($mask, undef, $raw) = code_mask($s);
    return with_raw($orig, $depth) if $raw && !$NO_RAW;
    my ($dq_open, $esc_end) = (0, -1);
    my $lit_end = -1;    # 最後一個引號或跳脫片段在 $out 裡的結尾
    my $word_end = 0;    # 會執行的字串位置上，已經看過有沒有跳脫空白的字到哪裡結束；同一個字只看一次
    # 整個字只由空引號組成（''、""、''""）時 shell 仍給程式一個空字；去掉它，後面每個字都錯位（git -C '' 吃掉子命令），
    # 所以印一個空引號 token，引號種類取第一段。緊貼別的字元時（g''it、a""b、-C""）回 0，照舊去掉。
    # $next 是結尾引號之後的位置；後面還接著字元時先記下第一段的引號，等最後一段再印
    my ($empty_q, $empty_at) = ('', -1);
    my $empty_word = sub {
        my ($q, $next) = @_;
        return 0 if $out ne '' && substr($out, -1) !~ /[\s;&|()<>]/;
        $q = $empty_q if $empty_at == length $out;
        # shell 切字前就拿掉續行，''\⏎ push 的下一個字元是空白；只認反斜線緊接換行，''\\⏎ 的反斜線是被跳脫的字元
        $next += 2 while substr($s, $next, 2) eq "\\\n";
        if ($next < $n && substr($s, $next, 1) !~ /[\s;&|()<>]/) { ($empty_q, $empty_at) = ($q, length $out); return 1 }
        $out .= $q x 2;
        return 1;
    };
    while ($i < $n) {
        my $c = substr $s, $i, 1;
        if ($SHELL_ONLY && $c ne "\n" && substr($mask, $i, 1) eq 'c') { $i++; next }
        # bash -c git\ push、env -Sgit\ push：空白被跳脫，整串是一個字，這個字就是會執行的字串
        if ($i && $i >= $word_end && $c !~ /\s/ && substr($s, $i - 1, 1) =~ /[\sS=]/ && substr($mask, $i, 1) ne 'c' && runs_string($out)) {
            pos($s) = $i;
            if ($s =~ /\G$HEREDOC_WORD/gc) {
                $word_end = pos $s;
                my $word = substr $s, $i, $word_end - $i;
                if (has_escaped_blank($word)) {
                    (my $text, $i) = run_text($out, unquote_word($word), $s, $word_end, $mask, $depth);
                    $out .= $text;
                    $lit_end = length $out;
                    next;
                }
            }
        }
        if ($c eq '\\') {
            my $next = substr $s, $i + 1, 1;
            # c\ommit、g\it、-\-no-pager、--git-dir\=x：bash 把 \o、\-、\= 當 o、-、=，一律還原，不管前面接什麼前綴；
            # 只有 commit 閘門讀的目錄（$DIR_ARG）保留跳脫，閘門靠它認出讀不出來的目錄。空白、運算子這類會改切字的跳脫不還原。
            # 只看 $out 最後 256 字：每個反斜線都掃整串 $out 會變成二次方
            if ($next =~ /^[\w=-]$/ && substr($out, -256) !~ $DIR_ARG) { $out .= $next }
            elsif ($next eq "\n") { }                     # 行尾續行：bash 把反斜線與換行整個拿掉
            elsif ($SHELL_ONLY && $next =~ /^[*?\[]$/) { $out .= literal($next) }
            else { $out .= "\\$next" }
            $lit_end = length $out if $next ne "\n";
            $i += 2;
            $esc_end = $i;
            next;
        }
        my $prev = $i ? substr($s, $i - 1, 1) : '';
        # 註解裡的撇號（# it's、#'b）不是引號，照一般字元輸出
        if ($c eq $SQ && substr($mask, $i, 1) eq 'c') {
            $out .= $c;
            $i++;
            next;
        }
        # 前一個字不是程式碼（引號裡、跳脫的字）就不當緊貼字的片段開頭
        if ($c eq $SQ && $prev =~ /[\w]/ && substr($mask, $i - 1, 1) eq '1' && !runs_string($out)) {
            # g''it、g'i't：緊貼著字的單引號片段是指令字的一部分，沒有空白就去掉引號，含運算子字元時（x'|'y）換成 ''；
            # 其他的（don't … it's）保留兩個引號，片段裡的 " 不能被當成雙引號開頭，片段裡的 g\it 照樣還原。
            # 片段不是新的一層求值，遞迴不加深度
            my $end = index $s, $SQ, $i + 1;
            if ($end >= 0) {
                my $body = substr $s, $i + 1, $end - $i - 1;
                $out .= $body !~ /^[^\s\\\$`"']*$/ ? $SQ . skeleton($body, $depth) . $SQ : $body =~ $OPERATOR ? "''" : literal($body);
                $lit_end = length $out;
                $i = $end + 1;
                next;
            }
        }
        # 迴圈走到的 ' 不會是被跳脫的（反斜線分支一次吃兩個字元），所以 \\' 的 ' 是真引號；\$' 的 $ 被跳脫了，不是 $'…'
        # $$' 的 $$ 是 PID，後面的 ' 是一般單引號
        my $ansi = $prev eq '$' && $i != $esc_end && ($i < 2 || substr($s, $i - 2, 1) ne '$');
        if ($c eq $SQ && ($prev !~ /\w/ || runs_string($out))) {
            my $end = $i + 1;
            if ($ansi) { $end += substr($s, $end, 1) eq '\\' ? 2 : 1 while $end < $n && substr($s, $end, 1) ne $SQ }
            else { $end = index $s, $SQ, $end }
            $end = -1 if $end >= $n;
            if ($end >= 0) {
                my $body = substr $s, $i + 1, $end - $i - 1;
                $i = $end + 1;
                if ($ansi) {
                    # $out ends with the $ of $'…'; bash -c and eval run the decoded text, and a single word is that word
                    my $text = ansi_c($body);
                    if (runs_string(substr $out, 0, -1)) { chop $out; (my $run, $i) = run_text($out, $text, $s, $i, $mask, $depth); $out .= $run }
                    elsif ($text =~ m{^[\w./-]+$}) { chop $out; $out .= $text }
                    else { $out .= $SQ . literal($body) . $SQ }
                }
                elsif (runs_string($out)) { (my $text, $i) = run_text($out, $body, $s, $i, $mask, $depth); $out .= $text }
                elsif ($body eq '' && $empty_word->($SQ, $i)) { }
                elsif ($body =~ /^\S*$/ && $body !~ $OPERATOR) { $out .= literal($body =~ s{\\}{\\\\}gr) }    # 單引號裡的反斜線是字面字元，去掉引號後要寫成 \\
                else { $out .= "''" }
                $lit_end = length $out;
                next;
            }
        }
        # 沒結尾的雙引號之後，" 一律當一般字元：再配對會把夾在中間的指令收成 ""，每個都用 skip_dq 重掃到尾又是二次方
        if ($c eq '"' && !$dq_open) {
            # $"…" is bash's locale string: outside a translation it is the same as "…", so $"git" runs git
            chop $out if $prev eq '$' && $i != $esc_end && ($i < 2 || substr($s, $i - 2, 1) ne '$') && substr($out, -1) eq '$';
            my $end = skip_dq($s, $i);
            $dq_open = $end >= $n;
            if ($end < $n) {
                my $body = substr $s, $i + 1, $end - $i - 1;
                $i = $end + 1;
                if (runs_string($out)) {
                    (my $plain = $body) =~ s/\\(["\\\$`])/$1/g;
                    (my $text, $i) = run_text($out, $plain, $s, $i, $mask, $depth);
                    $out .= $text;
                } elsif ($body eq '' && $empty_word->('"', $i)) {
                    $lit_end = length $out;
                } elsif ($body =~ /^[^\s\\\$`]*$/ && $body !~ $OPERATOR) {
                    $out .= literal($body);
                    $lit_end = length $out;
                } else {
                    $out .= '""';
                    $out .= inline(skeleton($_, $depth + 1)) for substitutions($body);
                }
                next;
            }
        }
        # 重導向兩邊補空白：git>/dev/null 的 git、GIT_CONFIG_PARAMETERS>/dev/null 的名字要單獨成字，後面的 hook 才比得到字尾。
        # 緊貼在前面、沒加引號的 fd（2>、{fd}>）屬於運算子；'2'>f、\2>f 有一部分加了引號或跳脫，是參數不是 fd，要分開，去掉引號後意思才一樣。
        # >& <& 後面接的是 fd，不分開；<( >( 是程序替換、<< 是 heredoc 或位移，不動
        if (substr($mask, $i, 1) eq '1' && $prev !~ ($c eq '&' ? qr/[&|]/ : qr/</) && substr($s, $i, 3) =~ /\A(&>>?|>>|>\||>&|<<<|<&|<>|>|<)/) {
            my $op = $1;
            my $next = substr $s, $i + length $op, 1;
            unless ($next eq '(' || ($op eq '<' && $next eq '<')) {
                my $fd = $c ne '&' && substr($out, -256) =~ /(?<![^\s;&|()])(\d+|\{\w+\})\z/ && $lit_end < length($out) - length($1);
                $out .= ' ' unless $fd || $out eq '' || $out =~ /\s\z/;
                $out .= $op;
                $i += length $op;
                $out .= ' ' unless $op =~ /&\z/ || $i >= $n || substr($s, $i, 1) =~ /\s/;
                next;
            }
        }
        $out .= $c;
        $i++;
    }
    return $SHELL_ONLY ? drop_tests($out) : $out;
}

local $/;
my $cmd = <STDIN> // '';
# shortcut: 沒結尾的 heredoc 開頭每個都重掃後面全文（二次方），hook 逾時等於放行，所以超過上限就原樣輸出（引號與 heredoc 本體都不去除，比對只會更嚴）；真有超過 32KB 的指令，分次執行或請人放行
print length($cmd) > MAX_BYTES ? $cmd : skeleton($cmd, 0);
