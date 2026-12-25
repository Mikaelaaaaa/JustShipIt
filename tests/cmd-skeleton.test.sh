#!/usr/bin/env bash
# hooks/cmd-skeleton.pl：切開指令字的引號與跳脫要還原；引號、註解、跳脫內的 heredoc 記號不吞後續行。
# 驗收：openspec/changes/agent-20261111-2326/specs/command-gate-bypass/spec.md「指令骨架去掉切開指令字的引號與跳脫」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/hooks/cmd-skeleton.pl"
skel() { printf '%s' "$1" | perl "$SK"; }
has_commit() { case "$(skel "$1")" in *"git commit"*) return 0 ;; *) return 1 ;; esac; }

# --- 切開指令字：還原成 git commit ---
has_commit "g''it commit -m x" || fail "g''it：$(skel "g''it commit -m x")"
has_commit "git commi''t -m x" || fail "git commi''t：$(skel "git commi''t -m x")"
has_commit 'git c\ommit -m x' || fail 'git c\ommit：'"$(skel 'git c\ommit -m x')"
has_commit '"git" commit -m x' || fail '"git" commit'
has_commit "g'i't commit -m x" || fail "g'i't：$(skel "g'i't commit -m x")"
has_commit "$(printf 'git \\\ncommit -m x')" || fail "行尾續行的 git commit：$(skel "$(printf 'git \\\ncommit -m x')")"

# --- 反例：不是 git commit 的字不能被湊成 git commit ---
has_commit "echo 'git commit' x" && fail "單引號字串內的 git commit 不是指令：$(skel "echo 'git commit' x")"
has_commit "echo don't commit it's" && fail "撇號不是引號：$(skel "echo don't commit it's")"

# --- 緊貼字的單引號片段、$'…' 的 \'、跳脫反斜線後的真引號：片段裡的 " 不吞後一條指令 ---
has_commit "echo a'b \"'; git commit -m x; echo \"'\"" || fail "緊貼字的單引號片段吞掉了 commit：$(skel "echo a'b \"'; git commit -m x; echo \"'\"")"
has_commit "echo \$'\\' \"'; git commit -m x; echo \"'\"" || fail "\$'…' 的 \\' 吞掉了 commit：$(skel "echo \$'\\' \"'; git commit -m x; echo \"'\"")"
has_commit "echo \\\\'a \"'; git commit -m x; echo \"'\"" || fail "\\\\' 之後的引號吞掉了 commit：$(skel "echo \\\\'a \"'; git commit -m x; echo \"'\"")"
[ "$(skel "echo don't commit it's")" = "echo don't commit it's" ] || fail "撇號文字的骨架要原樣保留：$(skel "echo don't commit it's")"
has_commit "echo \\\\'git commit -m x'" && fail "\\\\' 之後的單引號字串不是指令：$(skel "echo \\\\'git commit -m x'")"

# --- heredoc 記號在引號、註解、跳脫內：後一行的 commit 仍在骨架裡 ---
has_commit "$(printf 'echo "<<EOF"\ngit commit -m x\nEOF')" || fail "雙引號內的 <<EOF 吞掉了 commit"
has_commit "$(printf "echo '<<EOF'\ngit commit -m x\nEOF")" || fail "單引號內的 <<EOF 吞掉了 commit"
has_commit "$(printf 'true # cat <<EOF\ngit commit -m x\nEOF')" || fail "註解內的 <<EOF 吞掉了 commit"
has_commit "$(printf 'echo \\<<EOF\ngit commit -m x\nEOF')" || fail '跳脫的 \<<EOF 吞掉了 commit'

# --- 正例：真的 heredoc，本體仍被去掉 ---
has_commit "$(printf 'cat <<EOF\ngit commit -m x\nEOF')" && fail "真 heredoc 的本體要去掉：$(skel "$(printf 'cat <<EOF\ngit commit -m x\nEOF')")"
has_commit "$(printf 'cat <<-EOF\n\tgit commit -m x\n\tEOF')" && fail "<<- 的 heredoc 本體要去掉"
# 餵給直譯器的 heredoc 本體會被執行，整段保留
has_commit "$(printf 'bash <<EOF\ngit commit -m x\nEOF')" || fail "餵給 bash 的 heredoc 本體要保留"
# 算術裡的 << 是位移，不是 heredoc 開頭；同一行算術已閉合之後的真 heredoc 照樣去掉本體
has_commit "$(printf 'echo $((1<<2))\ngit commit -m x\n2')" || fail "\$(( )) 裡的 << 吞掉了 commit：$(skel "$(printf 'echo $((1<<2))\ngit commit -m x\n2')")"
has_commit "$(printf '(( y = 1<<2 ))\ngit commit -m x\n2')" || fail "(( )) 裡的 << 吞掉了 commit：$(skel "$(printf '(( y = 1<<2 ))\ngit commit -m x\n2')")"
has_commit "$(printf 'x=$((1)); cat <<EOF\ngit commit -m x\nEOF')" && fail "算術之後的真 heredoc 本體要去掉：$(skel "$(printf 'x=$((1)); cat <<EOF\ngit commit -m x\nEOF')")"
# 同一行有真 heredoc、前面還有被引號包住的 <<
has_commit "$(printf 'echo "a <<b" ; cat <<EOF\ngit commit -m x\nEOF')" && fail "引號內的 << 之後的真 heredoc 本體要去掉"
# --- R1.1：$'…\'…' 裡的 \' 是字面引號，<<EOF 還在字串裡，後一行的 commit 仍在骨架 ---
has_commit $'echo $\'\\\'<<EOF\'\ngit commit -m x\nEOF' || fail "ANSI-C 引號內的 <<EOF 吞掉了 commit：$(skel $'echo $\'\\\'<<EOF\'\ngit commit -m x\nEOF')"
# --- 骨架耗時對長度是線性的（hook 逾時等於放行）：2n 的最短 CPU 時間 < n 的 3 倍 + 0.2 秒 ---
# 量的是骨架程序的 CPU 時間，不含排程等待，機器忙不忙判定都一樣；heredoc、distinct 換行讓每個開頭都走到 code_mask 查表
# 驗收：openspec/changes/live-spec-skeleton-cpu-sync/subs/ratio-spec-sync/specs/command-gate-bypass/spec.md「骨架耗時對長度線性，以 CPU 時間判定」
for kind in heredoc dollar arith distinct; do
  got="$(perl "$OPSX_ROOT/tests/skeleton-ratio.pl" "$SK" "$kind" "$FX")" || fail "skeleton-ratio.pl ${kind} 沒跑完"
  case "$got" in
    *" ok both") ;;
    *) fail "${kind} 的骨架耗時不是線性或 git commit 不見（n 秒 2n 秒 判定）：${got}" ;;
  esac
done
# sys 時間二次方成長、user 時間很少的骨架要判成 slow：比例腳本只算 user 時這支會判成 ok，sys 算兩次時由 n 秒數區間報錯
# 後面那支空轉的二次方骨架每圈呼叫 times，sys 約佔 43%，它靠 n 秒數下限 0.5 抓只算 user 或只算 sys
# 驗收：openspec/changes/live-spec-skeleton-cpu-sync/subs/ratio-spec-sync/specs/command-gate-bypass/spec.md「sys 時間二次方成長的骨架判成 slow（正例）」
# 讀失敗就 die：停止條件只看 sys 時間，讀不到時會在 user 時間裡空轉不停
# user 時間超過目標的 25% 也 die：平台把讀 /dev/zero 記成 user 時，只算 user 的量法也會判 slow，這條就分不出來了
cat > "$FX/sys-quad-skeleton.pl" <<'EOF'
my $in = do { local $/; <STDIN> };
my $target = 0.6 * (length($in) / 16000) ** 2;
open my $z, '<', '/dev/zero' or die "cannot open /dev/zero: $!\n";
my $buf;
while ((times)[1] < $target) {
    die "讀 /dev/zero 的時間記成 user，這支假骨架分不出只算 user 的量法\n" if (times)[0] > 0.25 * $target;
    defined sysread($z, $buf, 1 << 20) or die "sysread /dev/zero: $!\n";
}
print $in;
EOF
got="$(perl "$OPSX_ROOT/tests/skeleton-ratio.pl" "$FX/sys-quad-skeleton.pl" arith "$FX")" || fail "skeleton-ratio.pl 對 sys 二次方骨架沒跑完"
case "$got" in *" slow both") ;; *) fail "sys 時間二次方成長的骨架要判成 slow（n 秒 2n 秒 判定）：${got}" ;; esac
# 實測 n 那次約 0.64 秒；sys 算兩次時約 1.25，判定照樣是 slow，只有秒數分得出來
perl -e 'exit !($ARGV[0] >= 0.5 && $ARGV[0] <= 1.0)' "${got%% *}" || fail "sys 二次方骨架 n 那次的 CPU 秒數要在 0.5 到 1.0 之間，量法把 sys 算兩次或只算 user 時會落在外面：${got}"
# 反例：耗時隨長度二次方成長的骨架要判成 slow
# 空轉到自己的 CPU 時間到 0.6 ×（長度 / 16000）² 秒為止，不寫死次數：機器多快 n 那次都約 0.6 秒，+ 0.2 的寬限蓋不掉 4 倍
cat > "$FX/quad-skeleton.pl" <<'EOF'
my $in = do { local $/; <STDIN> };
my $target = 0.6 * (length($in) / 16000) ** 2;
1 while do { my @t = times; $t[0] + $t[1] < $target };
print $in;
EOF
got="$(perl "$OPSX_ROOT/tests/skeleton-ratio.pl" "$FX/quad-skeleton.pl" arith "$FX")" || fail "skeleton-ratio.pl 對二次方骨架沒跑完"
case "$got" in *" slow both") ;; *) fail "二次方的骨架要判成 slow（n 秒 2n 秒 判定）：${got}" ;; esac
perl -e 'exit !($ARGV[0] >= 0.5 && $ARGV[0] <= 1.5)' "${got%% *}" || fail "二次方骨架 n 那次的 CPU 秒數要在 0.5 到 1.5 之間，不隨機器快慢變：${got}"
# 只等待、不用 CPU 的骨架判成線性：量的是 CPU 時間，經過時間的二次方成長不算
cat > "$FX/sleep-skeleton.pl" <<'EOF'
use Time::HiRes qw(sleep);
my $in = do { local $/; <STDIN> };
sleep(0.35 * (length($in) / 16000) ** 2);
print $in;
EOF
got="$(perl "$OPSX_ROOT/tests/skeleton-ratio.pl" "$FX/sleep-skeleton.pl" dollar "$FX")" || fail "skeleton-ratio.pl 對只等待的骨架沒跑完"
case "$got" in *" ok both") ;; *) fail "只等待的骨架要判成線性（n 秒 2n 秒 判定）：${got}" ;; esac
# 前面 4000 個沒結尾的 <<a 之後，真的 heredoc 本體照舊去掉
big="$(perl -e 'print "<<a\n" x 4000, "cat <<EOF\ngit commit -m x\nEOF"')"
has_commit "$big" && fail "4000 個沒結尾的 <<a 之後，真 heredoc 的本體要去掉"
has_commit 'echo "git commit -m x"' && fail "有結尾的雙引號字串要換成空字串：$(skel 'echo "git commit -m x"')"

# --- R1.2：指令位置的 \<字母> 還原，含 ; && 之後與絕對路徑的 git；參數位置的路徑字保留跳脫 ---
has_commit 'cd /tmp;g\it commit -m x' || fail '; 之後的 g\it：'"$(skel 'cd /tmp;g\it commit -m x')"
has_commit 'cd /tmp&&g\it commit -m x' || fail '&& 之後的 g\it：'"$(skel 'cd /tmp&&g\it commit -m x')"
has_commit '/usr/bin/g\it commit -m x' || fail '絕對路徑的 g\it：'"$(skel '/usr/bin/g\it commit -m x')"
has_commit '{ /usr/bin/g\it commit -m x; }' || fail '{ 之後的 g\it：'"$(skel '{ /usr/bin/g\it commit -m x; }')"
has_commit 'if /usr/bin/g\it commit -m x; then :; fi' || fail 'if 之後的 g\it：'"$(skel 'if /usr/bin/g\it commit -m x; then :; fi')"
has_commit '! /usr/bin/g\it commit -m x' || fail '! 之後的 g\it：'"$(skel '! /usr/bin/g\it commit -m x')"
has_commit 'time /usr/bin/g\it commit -m x' || fail 'time 之後的 g\it：'"$(skel 'time /usr/bin/g\it commit -m x')"
has_commit 'env /usr/bin/g\it commit -m x' || fail 'env 之後的 g\it：'"$(skel 'env /usr/bin/g\it commit -m x')"
has_commit 'command /usr/bin/g\it commit -m x' || fail 'command 之後的 g\it：'"$(skel 'command /usr/bin/g\it commit -m x')"
case "$(skel 'git -C /tmp/env\b commit -m x')" in *'/tmp/env\b'*) ;; *) fail "路徑裡的 env 不算前綴，跳脫要保留：$(skel 'git -C /tmp/env\b commit -m x')" ;; esac
case "$(skel 'git -C /tmp/a\b commit -m x')" in *'/tmp/a\b'*) ;; *) fail "參數位置的路徑字要保留跳脫：$(skel 'git -C /tmp/a\b commit -m x')" ;; esac

# --- 原樣保留的片段不能讓裡面的指令字逃過還原 ---
# 沒結尾的雙引號之後，指令位置的 g\it 照樣還原
has_commit $'# say "hi\ng\\it commit -m x' || fail "註解裡沒結尾的 \" 之後的 g\\it：$(skel $'# say "hi\ng\\it commit -m x')"
has_commit $'echo "$(echo a # it\'s\n)"; g\\it commit -m x' || fail "\$( 裡註解的撇號之後的 g\\it：$(skel $'echo "$(echo a # it\'s\n)"; g\\it commit -m x')"
# 緊貼字、含空白的單引號片段保留引號，片段裡的指令字照樣還原
has_commit $'bash -c true\'; g\\it commit -m x\'' || fail "緊貼字的片段裡的 g\\it：$(skel $'bash -c true\'; g\\it commit -m x\'')"
# 引號裡的 (( 不是算術，同一行的真 heredoc 照樣剝掉，本體裡的 <<X 不吞後面的 commit
has_commit $'echo "((" ; cat <<EOF\ncat <<X\nEOF\ngit commit -m x\nX' || fail "引號裡的 (( 取消了真 heredoc：$(skel $'echo "((" ; cat <<EOF\ncat <<X\nEOF\ngit commit -m x\nX')"
# 被跳脫的 \$ 後面的 ' 是一般單引號，不是 $'…'
has_commit $'echo \\$\'\\\'\ng\\it commit -m x\necho \'y\'' || fail "\\\$' 被當成 \$'…'：$(skel $'echo \\$\'\\\'\ng\\it commit -m x\necho \'y\'')"
# 沒結尾的雙引號之後，後面的 " 不再配對，夾在中間的指令留在骨架
has_commit $'echo "$(echo a # it\'s\n)" ; git commit -m x ; echo $(echo "a")' || fail "沒結尾的 \" 之後，\$(echo \"a\") 的引號吞掉了 commit：$(skel $'echo "$(echo a # it\'s\n)" ; git commit -m x ; echo $(echo "a")')"
has_commit $'echo "$(echo a # it\'s\n)" ; git commit -m x ; echo \\"' || fail "沒結尾的 \" 之後，\\\\\" 吞掉了 commit：$(skel $'echo "$(echo a # it\'s\n)" ; git commit -m x ; echo \\"')"
case "$(skel $'echo "$(echo a # (\n)" ; git push ; echo "x"')" in *"git push"*) ;; *) fail "沒結尾的 \" 之後的 git push 不見：$(skel $'echo "$(echo a # (\n)" ; git push ; echo "x"')" ;; esac
# 註解裡的撇號不是單引號開頭
has_commit $'# it\'s\necho \'x \' ; git commit -m x ; echo \' y\'' || fail "註解撇號讓引號錯位：$(skel $'# it\'s\necho \'x \' ; git commit -m x ; echo \' y\'')"
# 第 3 層的緊貼字片段照樣還原
has_commit $'echo "$(echo "$(echo "$(bash -c x\'; g\\it commit -m x\')")")"' || fail "第 3 層緊貼字片段的 g\\it：$(skel $'echo "$(echo "$(echo "$(bash -c x\'; g\\it commit -m x\')")")"')"
# $$ 後面的 ' 是一般單引號
has_commit $'echo $$\'\\\' ; g\\it commit -m x ; echo \'y\'' || fail "\$\$' 被當成 \$'…'：$(skel $'echo $$\'\\\' ; g\\it commit -m x ; echo \'y\'')"

# --- 註解裡的撇號不開單引號，註解之後的 commit 留在骨架 ---
has_commit $'# a \'b\ngit commit -m \'x\'' || fail "註解撇號之後的 commit：$(skel $'# a \'b\ngit commit -m \'x\'')"
has_commit $'true # it\'s\ngit commit -m \'x\'' || fail "行尾註解撇號之後的 commit：$(skel $'true # it\'s\ngit commit -m \'x\'')"
has_commit $'#\'b\ngit commit -m \'x\'' || fail "緊接在 # 後的撇號之後的 commit：$(skel $'#\'b\ngit commit -m \'x\'')"
has_commit $'echo "a" # x \'y\ngit commit -m \'z\'' || fail "雙引號字串後的註解撇號之後的 commit：$(skel $'echo "a" # x \'y\ngit commit -m \'z\'')"

# --- \<字母> 不管前綴一律還原；只有 commit 閘門讀的目錄保留跳脫 ---
for c in 'FOO=1 /usr/bin/g\it commit -m x' 'sudo /usr/bin/g\it commit -m x' 'nohup /usr/bin/g\it commit -m x' 'env -i /usr/bin/g\it commit -m x' \
  'timeout 5 /usr/bin/g\it commit -m x' 'if true; then /usr/bin/g\it commit -m x; fi' 'echo x | xargs /usr/bin/g\it commit -m'; do
  has_commit "$c" || fail "前綴之後的 g\\it 要還原（${c}）：$(skel "$c")"
done
for row in 'git -C /tmp/a\b commit -m x|/tmp/a\b' 'cd /tmp/a\b && git commit -m x|/tmp/a\b' 'git --git-dir=/tmp/a\b/.git commit -m x|/tmp/a\b/.git' \
  'git -C /tmp/env\b commit -m x|/tmp/env\b' 'pushd /tmp/a\b && git commit -m x|/tmp/a\b' 'cd -P /tmp/a\b && git commit -m x|/tmp/a\b' \
  'git --work-tree /tmp/a\b commit -m x|/tmp/a\b' 'chdir /tmp/a\b && git commit -m x|/tmp/a\b' 'cd -q /tmp/a\b && git commit -m x|/tmp/a\b'; do
  case "$(skel "${row%|*}")" in *"${row##*|}"*) ;; *) fail "讀目錄的位置要保留跳脫（${row%|*}）：$(skel "${row%|*}")" ;; esac
done

# --- 空本體 heredoc 在下一行結束，後面的指令留在骨架裡 ---
# 驗收：openspec/changes/guard-hook-parse-gaps/specs/skeleton-empty-heredoc/spec.md
for row in $'cat <<EOF\nEOF\necho VISIBLE\ncat <<EOF\nx\nEOF|echo VISIBLE' \
  $'cat <<\'EOF\'\nEOF\ngit push --force origin feat|git push --force origin feat' \
  $'cat <<EOF\nEOF\ngit commit -m x|git commit -m x' \
  $'cat <<-EOF\n\tEOF\necho VISIBLE|echo VISIBLE' \
  $'cat <<EOF\nEOF|cat <<EOF' \
  $'cat <<"E\nF"\nE\nF\ngit commit -m x\ncat <<"E\nF"\nx\nE\nF|git commit -m x'; do
  case "$(skel "${row%|*}")" in *"${row##*|}"*) ;; *) fail "空本體 heredoc 之後要看到 ${row##*|}：$(skel "${row%|*}")" ;; esac
done
got="$(skel $'cat <<EOF\ngit push --force\nEOF\necho done')"
case "$got" in *"git push --force"*) fail "有本體的 heredoc 本體要去掉：${got}" ;; esac
case "$got" in *"echo done"*) ;; *) fail "有本體的 heredoc 之後的指令要留著：${got}" ;; esac

# --- 去掉引號後意思要一樣：引號包住的數字或 {名字} 接重導向不是 fd，單引號裡的反斜線是字面字元 ---
for row in "'2'>f|2 > f" '\2>f|2 > f' "1'2'>f|12 > f" "'{x}'>f|{x} > f" "'2'<f|2 < f" '2>f|2> f' '{x}>f|{x}> f' "'m\\ir'|m\\\\ir"; do
  assert_eq "$(skel "a ${row%%|*}")" "a ${row#*|}" "去引號後意思一樣：${row%%|*}"
done

# --- 重導向兩邊補空白，git>/dev/null 的 git 才是一個字；fd 數字、>& 後面的 fd、<( )、<< 不動 ---
# 驗收：openspec/changes/opsx-runtime-fixes/specs/commit-gate-spellings/spec.md「認成 git 指令」
for row in 'git>/dev/null ci -m x => git > /dev/null ci -m x' 'export GIT_CONFIG_PARAMETERS>/dev/null; git ci => export GIT_CONFIG_PARAMETERS > /dev/null; git ci' \
  'git<in ci => git < in ci' 'ls 2>/dev/null => ls 2> /dev/null' 'ls 2>&1 => ls 2>&1' 'ls>&2 => ls >&2' 'ls 2>&- => ls 2>&-' 'ls&>f => ls &> f' 'ls &>>f => ls &>> f' \
  'ls>>f => ls >> f' 'ls>|f => ls >| f' 'cat<>f => cat <> f' 'cat<<<x => cat <<< x' 'ls > f => ls > f' 'a&&>f b => a&& > f b' 'ls|&cat => ls|&cat' \
  'diff <(a) >(b) => diff <(a) >(b)' 'echo $((1<<2)) => echo $((1<<2))' 'git2>f => git2 > f' 'cat .gitignore => cat .gitignore' 'git-lfs pull => git-lfs pull'; do
  assert_eq "$(skel "${row%% => *}")" "${row#* => }" "重導向補空白：${row%% => *}"
done
assert_eq "$(printf '%s' 'git>/dev/null ci' | perl "$SK" --shell-only)" 'git > /dev/null ci' "--shell-only 也補空白"
assert_eq "$(skel "echo 'a>b'>f")" "echo '' > f" "引號裡的 > 不補"

# --- --subshells：字串與 heredoc 本體裡會執行的部分留成 $(…)，不攤成外層的段 ---
for row in 'echo "$(cd /x)"; git push|echo ""$(cd /x); git push' 'bash -c "cd /x"; git push|bash -c $(cd /x); git push' \
  "eval 'cd /x'; git push|eval \$(cd /x); git push" $'cat <<EOF\n$(cd /x)\nEOF\ngit push|cat <<EOF $(cd /x)\ngit push'; do
  got="$(printf '%s' "${row%|*}" | perl "$SK" --subshells)"
  assert_eq "$got" "${row##*|}" "--subshells：${row%|*}"
done
assert_eq "$(skel 'echo "$(cd /x)"; git push')" 'echo "" ; cd /x ; ; git push' "不帶 --subshells 的骨架照舊攤平"
printf 'x' | perl "$SK" --bogus 2>/dev/null && fail "cmd-skeleton.pl 不認得的選項要失敗"
# --keep-operators：含運算子字元的引號值去掉引號、保留內容（授權閘門靠它看到 URL 裡的 localhost）
for row in "git commit -m 'a|b'@@git commit -m a|b" "echo x'|'y@@echo x|y" 'curl -s "http://localhost:8791/x?a=1&b=2"@@curl -s http://localhost:8791/x?a=1&b=2'; do
  assert_eq "$(printf '%s' "${row%@@*}" | perl "$SK" --keep-operators)" "${row#*@@}" "--keep-operators：${row%@@*}"
done

# --- 引號值含 | & ; < > ( ) 時換成空引號，不含的照舊去掉引號 ---
# 驗收：openspec/changes/guard-git-env-export-forms/specs/skeleton-quoted-operators/spec.md
for row in "git commit -m 'a|b' a.txt|git commit -m '' a.txt" "git commit -m x '>notes.txt'|git commit -m x ''" \
  "git commit -m x ';' a.txt|git commit -m x '' a.txt" 'git commit -m "a&b" a.txt|git commit -m "" a.txt' \
  "git commit -m '(wip)' a.txt|git commit -m '' a.txt" "git commit -m '<' a.txt|git commit -m '' a.txt" \
  $'echo \'<<EOF\'\ngit commit -m x\nEOF|echo \'\'\ngit commit -m x\nEOF' \
  "git push origin 'main'|git push origin main" 'git push "--force" origin feat|git push --force origin feat' \
  "git commit -m 'a b' a.txt|git commit -m '' a.txt" "git push origin 'HEAD:main'|git push origin HEAD:main" \
  "echo x'|'y|echo x''y" "g'i't push origin feat|git push origin feat"; do
  assert_eq "$(skel "${row%|*}")" "${row##*|}" "骨架：${row%|*}"
done

# --- 整個字只由空引號組成時留一個空引號 token，緊貼字元的空引號照舊去掉 ---
# 驗收：openspec/changes/skeleton-empty-quoted-value/specs/skeleton-empty-quoted-word/spec.md
for row in 'git -C "" --shallow-file x push origin HEAD:main|git -C "" --shallow-file x push origin HEAD:main' \
  "git -C '' -C . push origin HEAD:main|git -C '' -C . push origin HEAD:main" "echo '' x|echo '' x" \
  "git -C ''\"\" push|git -C '' push" "git -C \"\"'' push|git -C \"\" push" 'git -C $"" push|git -C "" push' \
  "git -C ''|git -C ''" "cd '';git push|cd '';git push" \
  "g''it commit -m x|git commit -m x" 'echo a""b|echo ab' 'git -C"" push origin feat|git -C push origin feat' \
  "git commi''t -m x|git commit -m x" "echo ''x|echo x"; do
  assert_eq "$(printf '%s' "${row%|*}" | perl "$SK" --shell-only)" "${row##*|}" "空引號字：${row%|*}"
done
# 空引號後面接續行：shell 先拿掉續行再切字，續行後是字界時照樣保留空引號 token，後面緊接字元時照舊去掉
# 驗收：openspec/changes/skeleton-empty-quote-newline/specs/skeleton-empty-quoted-word/spec.md
for row in $'git -C \'\'\\\n push origin HEAD:main|git -C \'\' push origin HEAD:main' \
  $'git -C ""\\\n push origin HEAD:main|git -C "" push origin HEAD:main' \
  $'git -C \'\'\\\n\\\n push origin HEAD:main|git -C \'\' push origin HEAD:main' \
  $'git -C \'\'\\\n\'\'\\\n push origin HEAD:main|git -C \'\' push origin HEAD:main' \
  $'git -C \'\'\\\n|git -C \'\'' $'git -C \'\'\\\n;git push|git -C \'\';git push' \
  $'git -C \'\'\\\npush origin HEAD:main|git -C push origin HEAD:main' $'g\'\'\\\nit push|git push' \
  $'g\\\n\'\'it push|git push' $'git -C \'\'\\\\\n push|git -C \\\\\n push'; do
  assert_eq "$(printf '%s' "${row%|*}" | perl "$SK" --shell-only)" "${row##*|}" "空引號字接續行：${row%|*}"
done

# --- gitdirs：cd 的同義寫法照 cd 追，目標看 shell 狀態的 cd 算不準（印空目錄） ---
# 驗收：openspec/changes/guard-cd-synonyms/specs/guard-git-target-repo/spec.md
# 印「子命令 目錄」：只印目錄的話，算不出（空目錄）跟整段消失分不出來
gitdir() { printf '%s' "$2" | perl "$SK" --subshells | python3 -I "$OPSX_ROOT/bin/lib/cmdsegments.py" gitdirs "$1" | cut -d $'\x1f' -f 1,4 | tr '\037' ' '; }
gitsub() { case "$1" in *"git commit"*) echo commit ;; *) echo push ;; esac; }
for row in 'chdir /r/main-repo && git push origin HEAD|/r/main-repo' 'chdir /r/main-repo; git push origin HEAD|' \
  'cd -q /r/main-repo; git push origin HEAD|' $'cd -s /r/main-repo\ngit push origin HEAD|' 'cd -e /r/main-repo; git push origin HEAD|' \
  'cd -P /r/main-repo; git push origin HEAD|/r/main-repo' 'chdir /r/feat-repo; git push origin feat|/r/feat-repo' \
  'cd -- -q /r/main-repo && git push origin HEAD|' 'cd -- ./sub && git commit -m x|/r/feat-repo/sub' 'cd -- sub && git commit -m x|' \
  'cd +1 && git commit -m x|' \
  'cd -q /r/main-repo && git push origin HEAD|/r/main-repo' 'chdir -P /r/main-repo && git push origin HEAD|/r/main-repo' \
  'pushd -q /r/main-repo && git push origin HEAD|/r/main-repo' 'cd -s /r/main-repo && git push origin HEAD|/r/main-repo' \
  'cd sub && git commit -m x|' 'chdir sub && git push origin feat|' 'cd feat main && git push origin feat|' \
  'cd /r/feat-repo /r/main-repo && git push origin feat|' 'pushd +1 && git push origin feat|' 'pushd -1 && git commit -m x|' \
  'chdir feat main && git commit -m x|' 'pushd sub && git commit -m x|' 'cd -q sub && git commit -m x|' \
  'cd ./sub && git commit -m x|/r/feat-repo/sub' 'cd ../feat-repo && git commit -m x|/r/feat-repo' \
  'cd ./sub && cd ../ && git commit -m x|/r/feat-repo' 'cd . && git commit -m x|/r/feat-repo' 'cd .. && git commit -m x|/r' \
  'grep chdir notes.txt && git commit -m x|' 'cd /r/feat-repo && cd /r/main-repo && cd -q /r/feat-repo; git push origin HEAD|' \
  'cd -e /r/main-repo && cd -q /r/feat-repo; git push origin HEAD|'; do
  assert_eq "$(gitdir /r/feat-repo "${row%|*}")" "$(gitsub "${row%|*}") ${row##*|}" "gitdirs（cwd /r/feat-repo）：${row%|*}"
done
assert_eq "$(gitdir /r/main-repo 'chdir /r/feat-repo && git push origin feat')" "push /r/feat-repo" "gitdirs：chdir 換到 feature repo"
assert_eq "$(gitdir /r/main-repo 'chdir /r/feat-repo; chdir /r/feat-repo; git push origin HEAD')" "push " "gitdirs：算不出之後再 chdir，; 之後仍算不出"
assert_eq "$(gitdir /r/feat-repo 'cd sub && git status')" "" "gitdirs：沒有 push／commit 不印"

# --- 引號外的 \- 與 \= 跟 bash 一樣還原；讀目錄的位置與會改切字的跳脫照舊保留 ---
# 驗收：openspec/changes/guard-escape-fixes/specs/git-global-options/spec.md「骨架只還原選項字元，其他跳脫照舊」
for row in 'git -\-no-pager push|git --no-pager push' 'git --git-dir\=x push|git --git-dir=x push' 'git \-C x push|git -C x push' \
  'echo a\ b|echo a\ b' 'echo a\;b|echo a\;b' 'git -C a\-b commit -m x|git -C a\-b commit -m x' \
  'git --git-dir=a\-b commit|git --git-dir=a\-b commit' 'cd a\-b|cd a\-b' 'echo a\.b|echo a\.b'; do
  assert_eq "$(skel "${row%%|*}")" "${row#*|}" "骨架：${row%%|*}"
done

# --- env -S 的字串、以及 bash -c／eval／env -S 後面用跳脫空白寫的字，都照會執行的命令展開 ---
# 驗收：openspec/changes/guard-escape-fixes/specs/guard-git-target-repo/spec.md「會執行的字串裡的 push 照 push 判斷」
for row in "env -S 'git push x'|env -S \$(git push x)" 'env -S"git push x"|env -S$(git push x)' "env -S'git push x'|env -S\$(git push x)" \
  "env --split-string='git push x'|env --split-string=\$(git push x)" "env -vS 'git push x'|env -vS \$(git push x)" \
  "env -i A=1 -S 'git push x'|env -i A=1 -S \$(git push x)" 'env -S git\ push\ x|env -S $(git push x)' 'env -Sgit\ push\ x|env -S$(git push x)' \
  'env --split-string=git\ push\ x|env --split-string=$(git push x)' 'bash -c git\ push\ x|bash -c $(git push x)' \
  'eval git\ push\ x|eval $(git push x)' 'bash -c git\ "push"\ x; ls|bash -c $(git push x); ls' 'bash -c git\ -C\ /a\\\ b\ push|bash -c $(git -C /a\ b push)' \
  "env FOO='a b' git push x|env FOO='' git push x" 'env FOO=a\ b git push x|env FOO=a\ b git push x' 'bash -c "cd /a\ b"|bash -c $(cd /a\ b)' \
  '# eval a\ b|# eval a\ b' 'bash -c ls|bash -c ls' \
  "env -S 'git' push x|env -S \$(git push x)" "eval 'git' push x; ls|eval \$(git push x); ls" "bash -c 'git' push x|bash -c \$(git) push x" \
  "env A=1 git log -S 'git push'|env A=1 git log -S ''" $'cat .env\ngit log -S "git push"|cat .env\ngit log -S ""'; do
  assert_eq "$(printf '%s' "${row%%|*}" | perl "$SK" --subshells)" "${row#*|}" "會執行的字串：${row%%|*}"
done

# --- bash 的 -c 可以跟別的選項黏在一起、夾在 -o pipefail 之後或之前；eval 後面的 -- 略過 ---
# 驗收：openspec/changes/guard-command-recognition/specs/guard-command-words/spec.md「各種包法的推送 main 被擋」的 bash／eval 列
for row in "bash -euo pipefail -c 'git push x'|bash -euo pipefail -c \$(git push x)" "bash -c -e 'git push x'|bash -c -e \$(git push x)" \
  "eval -- 'git push x'|eval -- \$(git push x)" "bash -o pipefail -c 'git push x'|bash -o pipefail -c \$(git push x)" \
  "sh -e -c 'git push x'|sh -e -c \$(git push x)" "bash --noprofile -c -o pipefail 'git push x'|bash --noprofile -c -o pipefail \$(git push x)" \
  "bash -c ls 'git push x'|bash -c ls ''" "bash -o 'git push x'|bash -o ''" \
  "bash -O extglob -c 'git push x'|bash -O extglob -c \$(git push x)" "bash +O extglob -c 'git push x'|bash +O extglob -c \$(git push x)"; do
  assert_eq "$(printf '%s' "${row%%|*}" | perl "$SK" --subshells)" "${row#*|}" "-c 夾在別的選項間：${row%%|*}"
done

# --- $'…'：bash -c、eval 的字串照解開跳脫後的字面讀；單獨一個字（命令字 $'git'）換成字面字；其餘原樣 ---
for row in "bash -c \$'git push x'|bash -c \$(git push x)" "eval \$'git push x'|eval \$(git push x)" \
  "bash -c \$'git \\x70ush x'|bash -c \$(git push x)" "\$'git' push x|git push x" \
  "echo \$'a b'|echo \$'a b'" "echo \$'a\\tb'|echo \$'a\\tb'" "\$'\\u0067it' push x|git push x" "\$'g\\151t' push x|git push x" \
  "\$'git\\x00' push x|git push x" "bash -c \$'git push x\\x00; echo'|bash -c \$(git push x)" "bash -c \$'git \\U00000070ush x'|bash -c \$(git push x)"; do
  assert_eq "$(printf '%s' "${row%%|*}" | perl "$SK" --subshells)" "${row#*|}" "\$'…'：${row%%|*}"
done

# --- $"…"：locale 字串跟 "…" 一樣；$$ 後面的 " 是一般雙引號 ---
for row in "\$\"git\" push x|git push x" "echo \$\"hi\"|echo hi" "echo \$\$\"x\"|echo \$\$x"; do
  assert_eq "$(printf '%s' "${row%%|*}" | perl "$SK" --subshells)" "${row#*|}" "\$\"…\"：${row%%|*}"
done

# --- --shell-only：只留 shell 自己會執行的部分，留下的 > & ( 與萬用字元都有作用 ---
# 驗收：openspec/changes/guard-escape-fixes/specs/grant-gate-segments/spec.md「萬用字元只在來源時不擋」
shell_only() { printf '%s' "$1" | perl "$SK" --shell-only; }
for row in "cp a 'x[1]'|cp a x_1]" 'cp a "x*"|cp a x_' 'cp a x\[1]|cp a x_1]' 'cp a x*|cp a x*' 'echo $((5 & 3))|echo 0' '(( n > 3*2 )) && ls|0 && ls' \
  '[[ $a > b* ]] && ls|true && ls' 'echo [[ > a* ]]|echo [[ > a* ]]' '((git push) & (git add))|((git push) & (git add))' \
  $'ls # (git push)\nls x|ls \nls x'; do
  assert_eq "$(shell_only "${row%%|*}")" "${row#*|}" "--shell-only：${row%%|*}"
done

# --- # 只在 shell 拼好的字開頭才開註解：續行拿掉後、跳脫字元之後的 # 留在字裡 ---
# 驗收：openspec/changes/skeleton-continuation-hash/specs/skeleton-comment-start/spec.md「續行或跳脫空白後的 # 留在字裡」
for row in $'git -C x\\\n#y status a|git -C x#y status a' 'echo a\ #b; git status|echo a\ #b; git status' \
  $'echo y\\\n\\\n#d e|echo y#d e' 'echo a\;#b; git status|echo a\;#b; git status' \
  $'echo \'a\'\\\n#b status|echo a#b status' $'echo "a"\\\n#b status|echo a#b status'; do
  assert_eq "$(shell_only "${row%%|*}")" "${row#*|}" "--shell-only 續行與跳脫後的 #：${row%%|*}"
done
# 算術與參數展開裡的 # 不開註解，沒有結尾時一路到輸入結尾；${x:-"a}"#b}、${x:-${y}#b} 照 bash 實跑：# 留在字裡
# 驗收：openspec/changes/live-spec-skeleton-cpu-sync/subs/comment-start-contexts/specs/skeleton-comment-start/spec.md「算術與參數展開裡的 # 留在字裡」
for row in '(( #1 )); git status|0; git status' 'echo ${x:-a #b}; git status|echo ${x:-a #b}; git status' \
  '(( 2>#1 )); git status|0; git status' 'for (( i=0; i<#1; i++ )); do :; done; git status|for 0; do :; done; git status' \
  'echo ${x:-(#b}; git status|echo ${x:-(#b}; git status' 'echo ${x/>#a/Z}; git status|echo ${x/ > #a/Z}; git status' \
  'echo ${x:-a #b|echo ${x:-a #b' \
  'echo $(( #1 )); git status|echo 0; git status' 'echo ${x:-"a}" #b}; git status|echo ${x:-a} #b}; git status' \
  'echo ${x:-${y} #b}; git status|echo ${x:-${y} #b}; git status' '(( (1) + #1 )); git status|0; git status' \
  'echo ${x:-"a}"#b}; git status|echo ${x:-a}#b}; git status' 'echo ${x:-${y}#b}; git status|echo ${x:-${y}#b}; git status'; do
  assert_eq "$(shell_only "${row%|*}")" "${row##*|}" "--shell-only 算術與參數展開裡的 #：${row%|*}"
done
# bash 當成註解的文字不能被當成程式碼：裡面的引號或 <<B 會吞掉後面真的指令。每列照 bash 實跑，git status 都會執行
for c in $'echo ${x:-$(echo a #\'\n)}\ngit status\necho \'x\'' $'echo $(( $(echo 1 #\'\n) ))\ngit status\necho \'x\'' \
  'echo ${x:-$(echo }) #}; git status' $'echo $${ #\'\ngit status\necho \'x\'' $'((true) #\'\n)\ngit status\necho \'x\'' \
  $'((echo a) #<<E\n)\ngit status\nE' $'echo ${x:-$((echo a) )} #<<B\ngit status\nB' \
  $'cat <<\'A\'\n${\nA\necho x # <<B\ngit status\nB' $'cat <<\'A\'\n((\nA\necho x # <<B\ngit status\nB' \
  'echo `echo a >#b`; git status' 'echo `cat <#b`; git status' 'echo `echo a #b`; git status' \
  'echo ${x:-`echo a #b`}; git status' 'if(( #1 )); then :; fi; git status' 'while(( #1 )); do :; done; git status' \
  'for((i=0; i< #1; i++)); do :; done; git status' \
  $'cat <<"A"\n${\nA\necho x # } <<B\ngit status\nB' $'cat <<"A"\n`\nA\necho x # ` <<B\ngit status\nB' \
  $'cat <<"A"\n((\nA\necho x # )) <<B\ngit status\nB' $'cat <<"A"\n$((\nA\necho x # )) <<B\ngit status\nB' \
  $'echo ${x:-$(case a in a) : #\'\n;; esac)}\ngit status\necho \'x\'' $'((echo `: #))` ) #\'\n)\ngit status\necho \'x\'' \
  $'((echo $(: #)))\n) ) #\'\n)\ngit status\necho \'x\'' $'echo `: #\\`x`; : # ` <<B\ngit status\nB' \
  $'echo `true # \\` \'`\ngit status\necho \'x\''; do
  case "$(shell_only "$c")" in *'git status'*) ;; *) fail "--shell-only 要留下 bash 會執行的 git status：$c" ;; esac
  case "$(printf '%s' "$c" | perl "$SK")" in *'git status'*) ;; *) fail "骨架要留下 bash 會執行的 git status：$c" ;; esac
done
# 沒關上的 (( 與 $((：bash 整段報錯、什麼都不跑，所以 --shell-only 可以丟掉後面；守衛讀的骨架照樣留著 git status（design D5）
for c in '(( #1 ; git status' 'echo $(( #1 ; git status'; do
  case "$(printf '%s' "$c" | perl "$SK")" in *'git status'*) ;; *) fail "沒關上的算術：骨架要留著後面的 git status：$c" ;; esac
done
# 框裡的字首 # 到換行之間有引號、反引號或 << 時，整條原文交給守衛，後面再接上照常產生的骨架（多擋，不漏擋；design D16、D17）
for c in $'echo $(: # it\'s\n); ls' $'echo ${x:-$(: # <<E\n)}; ls' $'cat <<"A"\n${\nA\necho x # } <<B\ngit status\nB' \
  $'echo `: #\\`x`; : # ` <<B\ngit status\nB'; do
  out="$(shell_only "$c")"
  assert_eq "${out:0:${#c}}" "$c" "--shell-only 框裡註解有引號或 << 時開頭是原文：$c"
  [ "${#out}" -gt "${#c}" ] || fail "--shell-only 原文後面要接上骨架：$c"
done
# 原文裡的跳脫不拆，靠骨架那一份才看得到拆好的指令名
has_commit $'echo $(: # it\'s now\n); git c\\ommit -m wip' || fail "原文輸出時骨架那一份要有 git commit：$(skel $'echo $(: # it\'s now\n); git c\\ommit -m wip')"
# 展開（$(…)、$((…))、<(…)、>(…)）收尾與收尾反引號之後字還沒結束，# 留在字裡，bash 實跑每列後面的 git status 都會執行
# 驗收：openspec/changes/arith-close-hash-comment/specs/skeleton-comment-start/spec.md「展開收尾後的 # 留在字裡」
for row in 'echo $((1))#x; git status|echo 0#x; git status' 'echo $(echo 1)#; git status|echo $(echo 1)#; git status' \
  'echo <(true)#x; git status|echo <(true)#x; git status' 'echo >(cat)#x; git status|echo >(cat)#x; git status' \
  'echo $(echo a)$((2))#z; git status|echo $(echo a)0#z; git status' \
  'echo $(echo $(echo a))#x; git status|echo $(echo $(echo a))#x; git status' 'echo $(echo $((1))#x); git status|echo $(echo 0#x); git status' \
  'echo `echo 1`#x; git status|echo `echo 1`#x; git status'; do
  assert_eq "$(shell_only "${row%|*}")" "${row##*|}" "--shell-only 展開收尾後的 #：${row%|*}"
done
# 開頭反引號之後是字開頭，裡面的 # 開註解：沒有收尾反引號時到換行為止；收尾反引號被跳脫時不算收尾，之後的 # 留在字裡
# 驗收：openspec/changes/arith-close-hash-comment/specs/skeleton-comment-start/spec.md「反引號裡的註解」
for row in 'echo `echo \`echo b\``#x; git status|echo `echo \`echo b\``#x; git status'; do
  assert_eq "$(shell_only "${row%|*}")" "${row##*|}" "--shell-only 反引號裡的註解：${row%|*}"
done
# 註解到換行之間有收尾反引號或引號時，註解的邊界交給 $raw：輸出是原文接上骨架，推 main 在原文裡，守衛一定看得到
# 開頭反引號後緊接的 # 一律交給守衛：沒有收尾反引號時也是；shell 吃的 heredoc 本體留在文字裡且有奇數個反引號時，後面真正的收尾反引號會被當成開頭
# 驗收：openspec/changes/arith-close-hash-comment/specs/skeleton-comment-start/spec.md「反引號奇偶判錯時，開頭反引號後緊接的 # 交給守衛」
for c in 'echo `echo a #x`; git status' 'echo `#x`; git status' $'echo `#\'`; git status; echo \'x\'' $'echo `#x\ngit status' \
  $'bash <<\\E\ncat <<\\F\na ` b\nF\nE\necho `echo a`#x; git status'; do
  out="$(shell_only "$c")"
  assert_eq "${out:0:${#c}}" "$c" "--shell-only 反引號裡的註解有收尾反引號時開頭是原文：$c"
  [ "${#out}" -gt "${#c}" ] || fail "--shell-only 原文後面要接上骨架：$c"
done
# 驗收：同上 spec「真的註解照舊丟掉」
# 註解丟掉之後留下的空白與換行不算：比對去掉結尾空白後的整段骨架
trimmed() { local s; s="$(shell_only "$1")"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }
for row in 'echo x #c status|echo x' $'true # it\'s\n|true' $'echo x \\\n#c status|echo x' $'echo a;\\\n#b status|echo a;' \
  $'\\\n#x status|' '(( 1 )) #x; git status|0' '(( (1+2)*3 )) #x; git status|0' '(echo a)#x status|(echo a)' '((1))#x status|0'; do
  assert_eq "$(trimmed "${row%|*}")" "${row##*|}" "--shell-only 真的註解要丟掉：${row%|*}"
done
# $(…) 裡的巢狀括號不收命令替換：(true) 的 ) 之後 #b 仍是註解
assert_eq "$(trimmed $'echo ${x:-$( (true) #b\n)}; git status')" $'echo ${x:-$( (true) \n)}; git status' "--shell-only \$(…) 裡的巢狀括號"
# 轉向符號之後的 # 跟 bash 一樣開註解
# 驗收：openspec/changes/live-spec-skeleton-cpu-sync/subs/comment-start-contexts/specs/skeleton-comment-start/spec.md「轉向符號後的 # 開註解」
for row in 'echo a >#b; git status|echo a >' 'cat <#b; git status|cat <' 'echo a 2>#b; git status|echo a 2>'; do
  assert_eq "$(trimmed "${row%|*}")" "${row##*|}" "--shell-only 轉向符號後的 #：${row%|*}"
done

case "$(shell_only $'python3 - <<\'EOF\'\nprint(a & b)\nEOF\nls')" in *'&'*) fail "--shell-only：python 的 heredoc 本體要丟掉" ;; esac
case "$(shell_only $'bash <<\'EOF\'\ngit push x\nEOF')" in *'git push x'*) ;; *) fail "--shell-only：bash 的 heredoc 本體要留著" ;; esac
echo "cmd-skeleton ok"
