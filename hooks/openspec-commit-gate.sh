#!/usr/bin/env bash
# PreToolUse(Bash)：git commit 時，branch 要對到卡且 tasks.md 有勾，已勾 task 的「測試：」「相關：」檔都有跑在這次內容上的綠紀錄才放行；
# 子殼 branch（<主>--<子>）不要求勾，改查子殼 tasks.md 每個 task 的檔與子殼自己的紀錄。
# repo 沒有 workplan.yaml → 不擋（印一行「閘門未啟用」）。對不到 → deny；訊息帶 [no-change] 放行並記 bypass.log。
# 只看 branch 不看 index（Acmecorp-AI 的 pathspec commit 照用）。要求檔 §8.5。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
source "$OPSX_ROOT/bin/lib/common.sh"
source "$OPSX_ROOT/bin/lib/check.sh"

cmd="$(hook_cmd)"
sk="$(cmd_skeleton "$cmd")" || deny "opsx commit 閘門：perl 執行失敗，讀不到指令骨架，先擋下。確認 perl 可用"
# git 的寫法：反引號、$(…)、\git、絕對路徑都算；git 與 commit 之間可以夾全域選項：-c k=v、-C <dir>（可重複）、--git-dir[=]<d>、--work-tree[=]<d>、--namespace[=]<n>、--no-pager 這類不帶值的長選項。
# 值可以含反斜線跳脫的字元（\ 加任一字元算同一個字），這樣跳脫空白的路徑也讀得到、交給 unreadable_dir 擋。
# -c alias.<名>=… 可以把任何字變成 commit，只要出現就當成 commit 處理（寧可誤擋）。
git_word='(^|[^[:alnum:]_./-])(\\|[^[:space:];&|()`$]*/)?git'
tok='(\\.|[^[:space:]\\])+'
valued='-C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env|--exec-path|--attr-source'
# git 與子命令之間也可以夾重導向（git >/dev/null commit）；骨架已在重導向兩邊補空白，fd 數字與 >& 的目標緊貼運算子
redir="([0-9]+|\{[A-Za-z_][A-Za-z0-9_]*\})?(&>>?|>>|>\||>&|<<<|<&|<>|>|<)[[:space:]]*${tok}"
opt="(${valued})[[:space:]]+${tok}|--[a-z][a-z-]*(=${tok})?|-[A-Za-z]|${redir}"
commit_re="${git_word}(([[:space:]]+(${opt}))*)[[:space:]]+commit([[:space:];&|)]|\$)"
# git 設定的鍵不分大小寫；include.path 與 includeIf.<條件>.path 讀進另一份設定檔，檔裡可以有別名，一樣當別名寫入
alias_key='([Aa][Ll][Ii][Aa][Ss]\.|[Ii][Nn][Cc][Ll][Uu][Dd][Ee]([Ii][Ff]\.[^[:space:];&|]*)?\.[Pp][Aa][Tt][Hh])'
alias_re="${git_word}([[:space:]]+[^;&|"$'\n'"]*)?[[:space:]]-c[[:space:]]+${alias_key}"
# 找 commit：一般寫法或一次性別名。同一個 git 兩種都比中時，最長的那段吃掉整個呼叫，只算一個
find_re="(${commit_re})|(${alias_re})"
# command 與 builtin 之後是命令位置：command 只收全是 p 的選項（-v、-V 只印描述，不執行），可接 --
cmd_pre='command([[:space:]]+-p+)*([[:space:]]+--)?[[:space:]]+|builtin([[:space:]]+--)?[[:space:]]+'
# 在 git 設定寫入別名（git config alias.ci …）：別名的值可以用 bash 與 git 的引號、跳脫寫成 commit（com\mit、'c""ommit'、!f() { git commit; }），
# 之後用別名 commit 時骨架裡沒有 commit，閘門看不到，所以任何別名的寫入在設定當下就擋（--get、--unset、--list 這類讀取與刪除不擋）。
# 看骨架：commit 訊息之類引號裡只是提到這串字，不是在命令位置，不算
persist_re="${git_word}[[:space:]]([^;&|]*[[:space:]])?config[[:space:]]([^;&|]*[[:space:]])?${alias_key}[^[:space:];&|]*[[:space:]]+[^[:space:];&|#]"
readonly_re='(^|[[:space:]])--(get|get-all|get-regexp|unset|unset-all|list)([[:space:]]|$)'
# --config-env 與 GIT_CONFIG_* 賦值也能寫入別名；值在環境變數裡讀不出來，出現就當別名寫入（寧可誤擋）
# 賦值只在命令位置算：export 這類設定指令不用管後面有沒有 git，前綴賦值與 env 要在同一個指令裡接著 git
cfg_name='GIT_CONFIG_(COUNT|PARAMETERS|GLOBAL|SYSTEM|KEY_[0-9]+|VALUE_[0-9]+)'
cfg_re="${cfg_name}\+?="
# export 這類指令的參數可以只寫名字：名字後面接 =、+=、空白、指令分隔、重導向或行尾
cfg_arg_re="${cfg_name}([=+[:space:];&|)<>]|\$)"
nv_re='[A-Za-z_][A-Za-z0-9_]*\+?=[^[:space:];&|]*[[:space:]]+'
# 前綴賦值之後仍是命令位置：x=1 export GIT_CONFIG_COUNT 照樣匯出
pre_re="(^|[;&|({]|"$'\n'")[[:space:]]*((then|do|else|elif|if|while|until|time|!)[[:space:]]+|${cmd_pre}|${nv_re})*"
env_alias_re="(${git_word}([[:space:]]+[^;&|]*)?[[:space:]]--config-env([[:space:]=]|\$))"
env_alias_re+="|(${pre_re}(export|declare|typeset|readonly|local)[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*(${nv_re})*${cfg_re})"
# env 的選項可以帶值（env -u HOME），env 與賦值之間不逐個解析
env_alias_re+="|(${pre_re}(env([[:space:]]+[^;&|]*)?[[:space:]]+)?(${nv_re})*${cfg_re}[^;&|]*${git_word})"
is_alias=0
# 唯讀旗標只看 config 與 alias. 之間那一段（BASH_REMATCH[4]）；alias.<名> 後面沒有值就只是讀
if [[ "$sk" =~ $persist_re ]]; then
  alias_span="${BASH_REMATCH[4]}"
  [[ "$alias_span" =~ $readonly_re ]] || is_alias=1
fi
[[ "$sk" =~ $env_alias_re ]] && is_alias=1
# 裸名匯出（export GIT_CONFIG_COUNT）要整條指令有 git 才算，跟 hooks/_git-re.sh 的 GIT_INJECT_EXPORT 一致
bare_export_re="${pre_re}(export|declare|typeset|readonly|local)[[:space:]]+([^[:space:];&|]+[[:space:]]+)*${cfg_arg_re}"
# git 字後面接空白、指令分隔、重導向、反引號或行尾才是 git 指令（/tmp/gitcfg、git-lfs 不算）
git_cmd_re="${git_word}([[:space:];&|)<>\`]|\$)"
[[ "$sk" =~ $bare_export_re && "$sk" =~ $git_cmd_re ]] && is_alias=1
join_dir() { case "$2" in /*) printf '%s' "$2" ;; *) printf '%s/%s' "$1" "$2" ;; esac; }
unreadable_dir() { case "$1" in *[\"\'\$\`~\\]*|*[*?\[\{]*) return 0 ;; esac; return 1; }
check_dir() { # <路徑>：讀不出來就記進 bad_dirs
  case "$1" in
    '""'|"''") bad_dirs="$bad_dirs 引號包住的路徑" ;;
    -) bad_dirs="$bad_dirs 'cd -'（上一個目錄讀不出來）" ;;
    *) if unreadable_dir "$1"; then bad_dirs="$bad_dirs '$1'"; fi ;;
  esac
}
walk_opts() { # <全域選項>：依序走過，-C 的目錄照順序收進 c_dirs，--git-dir、--work-tree 的值存進 gitdir_v、wt_v，讀不出的目錄記進 bad_dirs
  local rest="$1"
  c_dirs=(); gitdir_v=''; wt_v=''
  while [ -n "${rest//[[:space:]]/}" ]; do
    if [[ "$rest" =~ ^[[:space:]]+-C[[:space:]]+(${tok}) ]]; then
      check_dir "${BASH_REMATCH[1]}"; c_dirs+=("${BASH_REMATCH[1]}")
    elif [[ "$rest" =~ ^[[:space:]]+--git-dir(=|[[:space:]]+)(${tok}) ]]; then
      check_dir "${BASH_REMATCH[2]}"; gitdir_v="${BASH_REMATCH[2]}"
    elif [[ "$rest" =~ ^[[:space:]]+--work-tree(=|[[:space:]]+)(${tok}) ]]; then
      check_dir "${BASH_REMATCH[2]}"; wt_v="${BASH_REMATCH[2]}"
    elif [[ "$rest" =~ ^[[:space:]]+(${valued})[[:space:]]+${tok} ]]; then :
    elif [[ "$rest" =~ ^[[:space:]]+--[a-z][a-z-]*(=${tok})? ]]; then :
    elif [[ "$rest" =~ ^[[:space:]]+-[A-Za-z] ]]; then :
    elif [[ "$rest" =~ ^[[:space:]]+${redir} ]]; then :
    else break; fi
    rest="${rest:${#BASH_REMATCH[0]}}"
  done
}
alias_target_is_commit() { # <全域選項> <子命令>：照這條 git 的 -C、--git-dir 指到的 repo 讀別名
  local bad_dirs='' dir d gd builtins
  walk_opts "$1"
  if [ -n "$bad_dirs" ]; then
    # 目錄讀不出就不知道那個 repo 的別名；git 自己的命令（內建與 exec-path 裡 git-submodule 這類腳本）不會被別名蓋掉，其餘一律當 commit（寧可誤擋）。
    # PATH 上的 git-* 不算：指令前面帶 PATH= 就找不到它，git 改跑同名別名
    builtins="$(git --list-cmds=main 2>/dev/null)"
    ! grep -qxF -- "$2" <<< "$builtins"; return
  fi
  dir="$(hook_cwd)"
  for d in "${c_dirs[@]+"${c_dirs[@]}"}"; do dir="$(join_dir "$dir" "$d")"; done
  gd=''; [ -z "$gitdir_v" ] || gd="$(join_dir "$dir" "$gitdir_v")"
  alias_is_commit "$2" "$dir" "$gd"
}
alias_is_commit() { # <子命令> <目錄> [<git-dir>]：那個 repo 設定裡這個名字的別名展開是 commit；別名可以接到另一個別名，最多追 5 層
  local name="$1" v _k w i
  local -a repo=(-C "$2")
  [ -z "${3:-}" ] || repo+=(--git-dir "$3")
  for _k in 1 2 3 4 5; do
    v="$(git "${repo[@]}" config --get "alias.${name}" 2>/dev/null)" || return 1
    if [ "${v:0:1}" = '!' ]; then
      [[ "$v" =~ (^|[^[:alnum:]_-])commit([^[:alnum:]_-]|$) ]]; return
    fi
    # 值可以先寫全域選項（-C 目錄 commit）：跳過選項與吃值選項的值，第一個不是選項的字才是子命令
    read -r -a w <<< "$v"
    name=''; i=0
    while [ "$i" -lt "${#w[@]}" ]; do
      case "${w[$i]}" in
        -C|-c|--git-dir|--work-tree|--namespace|--config-env|--attr-source|--super-prefix) i=$((i + 2)) ;;
        -*) i=$((i + 1)) ;;
        *) name="${w[$i]}"; break ;;
      esac
    done
    [ -n "$name" ] || return 1
    [ "$name" = commit ] && return 0
  done
  return 1
}
m0=''; opts=''; alias_commit=0
if [[ "$sk" =~ $commit_re ]]; then
  m0="${BASH_REMATCH[0]}"; opts="${BASH_REMATCH[3]}"
elif [[ "$sk" =~ $alias_re ]]; then
  m0="${BASH_REMATCH[0]}"; opts=''
  # 一次性別名的作用 repo 也照 git 的 -C、--git-dir 算：從這個 git 起，取到子命令之前的全域選項
  pre="${sk%%"$m0"*}"; from="${sk:${#pre}}"
  [[ "$from" =~ ^${git_word}(([[:space:]]+(${opt}))*) ]] && opts="${BASH_REMATCH[3]}"
else
  # 設定裡既有的別名（alias.ci=commit）：骨架裡沒有 commit，照這條 git 作用的 repo 的設定展開
  sub_re="${git_word}(([[:space:]]+(${opt}))*)[[:space:]]+([[:alnum:]][[:alnum:]_.-]*)([[:space:];&|)<>]|\$)"
  rest_a="$sk"
  while [[ "$rest_a" =~ $sub_re ]]; do
    m="${BASH_REMATCH[0]}"; o="${BASH_REMATCH[3]}"; s="${BASH_REMATCH[${#BASH_REMATCH[@]} - 2]}"
    rest_a="${rest_a#*"$m"}"
    if alias_target_is_commit "$o" "$s"; then m0="$m"; opts="$o"; alias_commit=1; break; fi
  done
  [ "$alias_commit" = 1 ] || [ "$is_alias" = 1 ] || exit 0
fi

# commit 實際作用的目錄決定對卡，不是 session cwd；hook_cwd 認 OPSX_CWD
in_quotes() { # <文字>：讀到結尾時還在引號裡就成立。單引號裡不認跳脫，雙引號裡與引號外認 \ 跳脫
  local s="$1" q='' i c
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    if [ -z "$q" ]; then
      case "$c" in \\) i=$((i + 1)) ;; \"|\') q="$c" ;; esac
    elif [ "$q" = '"' ]; then
      case "$c" in \\) i=$((i + 1)) ;; \") q='' ;; esac
    elif [ "$c" = "'" ]; then
      q=''
    fi
  done
  [ -n "$q" ]
}
unset OPSX_CWD
bad_dirs=''
before=" ${sk%%"$m0"*}"
# commit 前面的 cd 與 pushd 照順序疊起來（cd a && cd b 的 b 是相對 a）
# 只認命令開頭的 cd、chdir（zsh）、pushd（echo cd x 的 cd 是參數），前面可以有 NAME=值；bash 的 -P -L -e -@、zsh 的 -q -s 與 -- 略過；
# cd 本身在第 6 組，目錄在第 11 組
# ( 不算命令開頭：子程序裡的 cd 不改外層目錄，由 sub_cd 擋
dtok='(\\.|[^[:space:];&|)<>\\])+'
asg="[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+|then[[:space:]]+|do[[:space:]]+|else[[:space:]]+|elif[[:space:]]+|if[[:space:]]+|while[[:space:]]+|until[[:space:]]+|![[:space:]]+|time[[:space:]]+|${cmd_pre}"
cd_re="(^|[;&|{)]|"$'\n'")[[:space:]]*(${asg})*(cd|chdir|pushd)(([[:space:]]+-[PLeqs@]+)*([[:space:]]+--)?)([[:space:]]+(${dtok}))?([[:space:];&|)<>]|\$)"
cd_dirs=()
rest_cd="$before"
while [[ "$rest_cd" =~ $cd_re ]]; do
  if [ -z "${BASH_REMATCH[11]}" ]; then
    bad_dirs="$bad_dirs '${BASH_REMATCH[6]}'（沒有參數，回到哪個目錄讀不出來）"
  else
    check_dir "${BASH_REMATCH[11]}"; cd_dirs+=("${BASH_REMATCH[11]}")
  fi
  rest_cd="${rest_cd#*"${BASH_REMATCH[0]}"}"
done
# 緊接在 git commit 前面的 env -C <dir>、env --chdir[= ]<dir> 跟 git -C 一樣，排在前面的 cd 之後；目錄在第 6 組
# 只對同一個命令的 git 生效：env 那段不跨換行，git 前面也不能是分隔符
env_c_re="(^|[;&|({]|"$'\n'")[[:blank:]]*(${nv_re})*env([[:blank:]]+[^;&|"$'\n'"]*)?[[:blank:]]+(-C|--chdir)(=|[[:blank:]]+)(${dtok})([[:blank:]]+[^;&|"$'\n'"]*)?\$"
if [[ "${m0:0:1}" == [[:blank:]] && "$before" =~ $env_c_re ]]; then
  check_dir "${BASH_REMATCH[6]}"; cd_dirs+=("${BASH_REMATCH[6]}")
fi
# CDPATH 會改變相對 cd 的落點；GIT_DIR、GIT_WORK_TREE、GIT_COMMON_DIR 直接換掉 repo，都讀不出來
# 只認命令位置的賦值（前綴賦值、env 之後、export 這類設定指令之後）；echo GIT_DIR=x 的是參數。
# 變數名從比對尾端取，不靠組號：pre_re 的括號數會變
env_re="${pre_re}(env([[:space:]]+[^;&|]*)?[[:space:]]+|(export|declare|typeset|readonly|local)[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*)?(${nv_re})*(CDPATH|GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR)="
# 前綴賦值（不經 env、export 這類）後面接別的指令、再用分隔符接到 commit 時，只對那個指令生效，跳過接著找；
# 那個指令是 cd 或 pushd 時不跳：CDPATH 改了它的落點，落點會留到 commit
plain_re='(^|[^[:alnum:]_])(env|export|declare|typeset|readonly|local)[[:space:]]'
gone_re="^[^[:space:];&|]*[[:space:]]+(${nv_re})*([^[:space:];&|=]+)[^;&|"$'\n'"]*[;&|"$'\n'"]"
bad_env=''; rest_env="$before"
while [[ "$rest_env" =~ $env_re ]]; do
  hit="${BASH_REMATCH[0]}"; rest_env="${rest_env#*"$hit"}"
  if ! [[ "$hit" =~ $plain_re ]] && [[ "$rest_env" =~ $gone_re ]]; then
    case "${BASH_REMATCH[2]}" in cd|pushd) ;; *) continue ;; esac
  fi
  bad_env="${hit%=}"; bad_env="${bad_env##*[!A-Z_]}"; break
done
# 子程序（( )、$( )、反引號、sh -c、eval）裡的 cd 不影響外層目錄，骨架讀不出來（雙引號裡的 $( ) 沒有括號，sh -c 的內容被攤平成外層的 cd），
# 所以看原文第一個不在引號裡的 commit 之前那段：echo "git -c alias.x" 這類引號裡的字樣不是指令，不能把範圍截短；
# commit 訊息與 heredoc 本文在 commit 之後，不受影響。全部比中都在引號裡（bash -c "… git commit"）就看第一個
sub_re='(\(|`|(^|[^[:alnum:]_])(ba|z|k|da)?sh([[:space:]]+-[[:alnum:]]+)*[[:space:]]+-[[:alnum:]]*c|eval[[:space:]])'
cd_word_re='(^|[^[:alnum:]_.-])(cd|chdir|pushd)([[:space:]]|$)'
# 原文寫 git "commit" 或 -c "alias.ci=commit" 時對不上，改在去掉引號字元的原文上找
raw="$cmd"
[[ "$raw" =~ $find_re ]] || raw="${cmd//[\"\']/}"
raw_m=''; raw_before=''
if [[ "$raw" =~ $find_re ]]; then
  raw_m="${BASH_REMATCH[0]}"; raw_before="${raw%%"$raw_m"*}"
  rest_raw="$raw"; seen=''
  while [[ "$rest_raw" =~ $find_re ]]; do
    m="${BASH_REMATCH[0]}"; pre="${rest_raw%%"$m"*}"
    # 比中的第一個字可能是 git 前面那個引號（git_word 會吃掉前一個字），所以一起算
    if ! in_quotes "$seen$pre${m:0:1}"; then raw_m="$m"; raw_before="$seen$pre"; break; fi
    seen="$seen$pre$m"; rest_raw="${rest_raw#*"$m"}"
  done
fi
# 既有別名的 commit 在原文裡沒有 commit 字樣可找，改看骨架（子程序的內容攤平在外層，sh -c 與 cd 的字樣都還在）
[ "$alias_commit" = 1 ] && [ -z "$raw_m" ] && raw_before="$before"
sub_cd=0
[[ "$raw_before" =~ $sub_re && "$raw_before" =~ $cd_word_re ]] && sub_cd=1
# 管線裡與背景（單一 &）的 cd 在子程序執行，不改後面 commit 的目錄；先把 2>&1 的 & 去掉
pipe_cd_re='(^|[^|])\|[[:space:]]*(cd|chdir|pushd)([[:space:]]|$)'
bg_cd_re='(^|[;&|{]|'$'\n'')[[:space:]]*(cd|chdir|pushd)[[:space:]][^;&|]*(\|([^|]|$)|&([^&>]|$))'
before_s="${before//>&/>}"
if [[ "$before_s" =~ $pipe_cd_re || "$before_s" =~ $bg_cd_re ]]; then
  bad_dirs="$bad_dirs 'cd'（在管線或背景裡執行，不改後面 commit 的目錄）"
fi
# 兩個以上 commit 只判得了第一個
commit_n=0
rest_n="$sk"
while [[ "$rest_n" =~ $find_re ]]; do
  commit_n=$((commit_n + 1)); rest_n="${rest_n#*"${BASH_REMATCH[0]}"}"
done
# popd 回到哪個目錄要追目錄堆疊，讀不出來
popd_re='(^|[[:space:];&|(])popd([[:space:];&|)]|$)'
[[ "$before" =~ $popd_re ]] && bad_dirs="$bad_dirs 'popd'（回到哪個目錄讀不出來）"
# --git-dir 與 --work-tree 決定作用的 repo
walk_opts "$opts"
if [ -z "$bad_dirs" ]; then
  target="$(hook_cwd)"
  for d in "${cd_dirs[@]+"${cd_dirs[@]}"}"; do target="$(join_dir "$target" "$d")"; done
  for d in "${c_dirs[@]+"${c_dirs[@]}"}"; do target="$(join_dir "$target" "$d")"; done
  # repo 由 --git-dir 決定（HEAD 在那裡）；只給 --work-tree 不改 repo，仍是 cwd 與 -C 找到的那個
  if [ -n "$gitdir_v" ]; then
    base="$target"   # cd 與 -C 疊出來的目錄：相對的 --git-dir 與 --work-tree 都從這裡算
    gitdir_v="${gitdir_v%/}"
    gd="$(join_dir "$base" "$gitdir_v")"
    case "$gd" in
      */.git)
        target="${gd%/.git}"
        # work-tree 對不上時也要看得到 repo，deny 才出得來
        ! [ -d "$target" ] || export OPSX_CWD="$target"
        if [ -n "$wt_v" ]; then
          wt="$(join_dir "$base" "$wt_v")"
          [ "$(cd "$wt" 2>/dev/null && pwd -P)" = "$(cd "$target" 2>/dev/null && pwd -P)" ] \
            || bad_dirs="$bad_dirs '--work-tree ${wt_v}'（跟 --git-dir 不是同一個 repo）"
        fi ;;
      *) bad_dirs="$bad_dirs '--git-dir ${gitdir_v}'（不是 <repo>/.git）" ;;
    esac
  fi
  [ -n "$bad_dirs" ] || ! [ -d "$target" ] || export OPSX_CWD="$target"
fi

top="$(repo_top)"
# 子程序裡的 cd 會被骨架算進作用目錄（sh -c "cd /tmp"），第二個 commit 的目標也沒人算，
# 所以第一個目標之外，session 所在的 repo 也要看：有 workplan 就擋
if [ "$sub_cd" = 1 ] || [ "$commit_n" -ge 2 ]; then
  for t in "$top" "$(OPSX_CWD= repo_top)"; do
    [ -n "$t" ] && [ -f "$t/openspec/workplan.yaml" ] || continue
    [ "$sub_cd" = 1 ] && deny "opsx commit 閘門：commit 前面的子程序（( )、\$( )、反引號、sh -c、eval）裡有 cd，外層的作用目錄讀不出來。改成 cd /abs/path && git commit 或 git -C /abs/path commit。"
    deny "opsx commit 閘門：一個指令裡有 ${commit_n} 個 git commit，閘門只判得了第一個。分成兩個 Bash 呼叫，一個呼叫一個 commit。"
  done
fi
env_msg="opsx commit 閘門：指令在 commit 前面設了 ${bad_env}，commit 實際作用的 repo 讀不出來。拿掉 ${bad_env}，改用 cd /abs/path && git commit、git -C /abs/path commit，或 git --git-dir=<repo>/.git commit。"
# 上面算出的 repo 沒有 workplan 時，GIT_DIR、GIT_COMMON_DIR、CDPATH 的字面值可能指到有 workplan 的 repo：讀出來看那個 repo，讀不出來的值不算
if [ -n "$bad_env" ]; then
  env_base="${target:-$(hook_cwd)}"
  env_cands=()
  rest_env="$before"
  env_v_re="(^|[[:space:];&|(])(GIT_DIR|GIT_COMMON_DIR|CDPATH)=(${dtok})"
  while [[ "$rest_env" =~ $env_v_re ]]; do
    var="${BASH_REMATCH[2]}"; v="${BASH_REMATCH[3]}"; rest_env="${rest_env#*"${BASH_REMATCH[0]}"}"
    unreadable_dir "$v" && continue
    if [ "$var" = CDPATH ]; then
      # CDPATH 只影響相對路徑的 cd：每一項接上每個相對的 cd 目錄都是候選
      IFS=: read -ra cdp <<< "$v"
      for e in "${cdp[@]+"${cdp[@]}"}"; do
        for d in "${cd_dirs[@]+"${cd_dirs[@]}"}"; do
          case "$d" in /*) ;; *) env_cands+=("$(join_dir "$(join_dir "$(hook_cwd)" "$e")" "$d")") ;; esac
        done
      done
    else
      v="${v%/}"; env_cands+=("$(join_dir "$env_base" "${v%/.git}")")
    fi
  done
  for c in "${env_cands[@]+"${env_cands[@]}"}"; do
    [ -d "$c" ] || continue
    t="$(OPSX_CWD="$c" repo_top)"
    [ -n "$t" ] && [ -f "$t/openspec/workplan.yaml" ] && deny "$env_msg"
  done
fi
[ -n "$top" ] || exit 0
if [ ! -f "$top/openspec/workplan.yaml" ]; then
  ctx PreToolUse "opsx commit 閘門未啟用：這個 repo 還沒有 openspec/workplan.yaml（第一次 /opsx-workflow:propose 後自動生效）"; exit 0
fi

if [ "$is_alias" = 1 ]; then
  deny "opsx commit 閘門：指令把 commit 設成 git 別名，之後用別名 commit 時骨架裡沒有 commit，會繞過閘門。直接寫 git commit，不要設別名。"
fi

if [ -n "$bad_env" ]; then
  deny "$env_msg"
fi

if [ -n "$bad_dirs" ]; then
  deny "opsx commit 閘門：指令裡的目錄（${bad_dirs# }）讀不出 commit 實際作用的 repo：含空白、引號、變數、~ 或萬用字元，或 --git-dir 不是 <repo>/.git，或 cd -。改用不含空白的字面路徑（git -C /abs/path commit 或 cd /abs/path && git commit）。"
fi

# [no-change] 要在這個 commit 自己的訊息裡。-m 的字串交給 cmd_l3commit：它扣掉的 [no-change] 比原文少，就是有一個在訊息裡
nc_in_msg=0
l3="$(cmd_l3commit "$cmd")" || deny "opsx commit 閘門：perl 執行失敗，算不出 commit 訊息裡有沒有 [no-change]，先擋下。確認 perl 可用"
nc_cmd="${cmd//\[no-change\]/}"; nc_l3="${l3//\[no-change\]/}"
[ $(( ${#cmd} - ${#nc_cmd} )) -gt $(( ${#l3} - ${#nc_l3} )) ] && nc_in_msg=1
# -F -、--file=- 讀的 heredoc 本體也是訊息：結尾行要整行相同，<<- 先去掉行首 tab；找不到結尾行就不算
hd_re="^([^;&|]*[[:blank:]])?(-F[[:blank:]]*-|--file[=[:blank:]]+-)([[:blank:]][^;&|]*)?<<(-?)[[:blank:]]*[\"'\\\\]?([A-Za-z_][A-Za-z0-9_]*)"
case "$raw_m" in *[\;\&\|\)]|*$'\n'|'') hd_line='' ;; *) hd_line="${raw#*"$raw_m"}" ;; esac
if [ "$nc_in_msg" = 0 ] && [[ "$hd_line" == *$'\n'* && "${hd_line%%$'\n'*}" =~ $hd_re ]]; then
  hd_tab="${BASH_REMATCH[4]}"; hd_end="${BASH_REMATCH[5]}"; hd_hit=0
  while IFS= read -r ln; do
    [ "$hd_tab" = - ] && ln="${ln#"${ln%%[!$'\t']*}"}"
    if [ "$ln" = "$hd_end" ]; then nc_in_msg="$hd_hit"; break; fi
    [[ "$ln" == *'[no-change]'* ]] && hd_hit=1
  done <<< "${hd_line#*$'\n'}"
fi
if [ "$nc_in_msg" = 1 ]; then
  # opsx probe-hook 只問判決、不執行 commit，記下來就成了沒發生過的繞過
  [ -n "${OPSX_PROBE:-}" ] && { ctx PreToolUse "opsx：[no-change] 逃生口放行（試問，不記 bypass.log）"; exit 0; }
  mkdir -p "$OPSX_STATE_DIR"
  printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$(repo_name)" "$(branch)" "$(printf '%s' "$cmd" | tr '\n' ' ' | cut -c1-200)" | opsx_append "$OPSX_STATE_DIR/bypass.log"
  ctx PreToolUse "opsx：[no-change] 逃生口放行，記在 $OPSX_STATE_DIR/bypass.log"; exit 0
fi

if conflict="$(card_conflict)"; then
  deny "opsx commit 閘門：${conflict}，這個 commit 會進錯卡的分支。把 worktree 切回 pane 的卡的分支，或到那張卡自己的 worktree commit。"
fi
d="$(card_dir)"
if [ -z "$d" ]; then
  deny "opsx commit 閘門：branch '$(branch)' 對不到 openspec/changes/<slug>/。先 /opsx-workflow:propose 開卡（或 /opsx-workflow:explore），或在 commit 訊息加 [no-change] 說明為什麼這個 commit 不屬於任何 change。"
fi
slug="$(card_slug)"
# 只查規格格式，不查 tasks 勾選與缺檔：apply 中途這兩項本來就不齊。
# 子 change 的 subagent 在自己的 worktree 寫不到主 checkout 的 subs/<子>/specs/，叫它改只會每個 commit 都卡住
case "$slug" in
  *--*) spec_next="不要自己改 spec，也不要再 commit：停下，回報主 session 改主 checkout 的 ${d#"$top"/}/specs/，改好再接著做。" ;;
  *) spec_next="改好 spec 再 commit。" ;;
esac
# 清單讀不到是插件壞了，不擋使用者的 commit，但要讓 agent 知道沒查（Stop hook 會再查）
spec_skip=""
if spec_msg="$(spec_format_msg "$d" "$slug" "$spec_next" 2>/dev/null)"; then
  [ -z "$spec_msg" ] || deny "$spec_msg"
else
  spec_skip="opsx：規格檢查沒跑：$( (check_gherkin "$d" 2>&1 >/dev/null) | head -1 || true)"
fi
case "$slug" in
  *--*)
    # 子殼的 subagent 在 isolation worktree 寫不到主 repo 的 subs/<子>/tasks.md、勾不到，所以每個 task 都查
    [ -f "$d/tasks.md" ] || deny "opsx commit 閘門：${d#"$top"/} 沒有 tasks.md。先 /opsx-workflow:propose 寫出子殼的 tasks.md 再 commit；不屬於 task 的改動加 [no-change]。"
    which_tasks=all ;;
  *)
    if [ "$(tasks_done "$d")" -eq 0 ]; then
      deny "opsx commit 閘門：${d#"$top"/} 的 tasks.md 還沒有任何勾（$( [ -f "$d/tasks.md" ] && echo '有 tasks.md 但全未勾' || echo '沒有 tasks.md' )）。先 /opsx-workflow:apply 做完一個 task 並勾起來再 commit；不屬於 task 的改動加 [no-change]。"
    fi
    which_tasks=checked ;;
esac

msg="$(commit_record_check "$top" "$d" "$which_tasks" "$slug")" || deny "$msg"
[ -z "$spec_skip" ] || ctx PreToolUse "$spec_skip"
exit 0
