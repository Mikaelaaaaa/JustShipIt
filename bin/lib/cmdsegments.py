"""指令骨架（hooks/cmd-skeleton.pl 的輸出）的三種拆法，給 hooks/opsx-grant-gate.sh 用。

    cmdsegments.py split    stdin 一條骨架，每一段印一行。段以 &&、||、;、|、&、換行與子 shell 括號分隔；
                            重導向裡的 &（2>&1、>&2、>&檔名、&>檔名）不算分隔；$(…)、反引號、<(…)、>(…) 與算術 $((…)) 裡的
                            命令替換拆成自己的段。heredoc 骨架已經處理過（非直譯器的本體與結尾行已移掉），這裡不再碰。
    cmdsegments.py writes   stdin 一條骨架，每個寫檔目標印一行：重導向 >、>>、>&檔名，tee，cp 與 mv 的最後一個參數（再加上它當目錄時
                            每個來源放進去的路徑，單一來源讀不全時也加，見 copy_targets）與 -t 的資料夾，git mv 的最後一個參數，sed -i 改寫的檔，
                            yq -i 與 awk -i inplace 的每個非選項參數（分不出哪個是運算式，都算候選）；命令字前的關鍵字（{、then、!…）、NAME=值、
                            command、env、sudo、nice 這類包裝指令連同它們的選項與路徑前綴不算（command_words）。tee、cp、mv 的第一個全字的 --
                            （git mv 另認 --end-of-options）之後全是參數，以 - 開頭的字也是寫檔目標的候選。
                            參數照命令收到的字讀：重導向不算、跳脫還原、大括號展開；macOS 與 Linux 選項讀法不同時兩種目標都印。
    cmdsegments.py segment  stdin 一段指令，第一行印命令種類（cp、mv、tee、git mv、sed -i、yq -i、awk -i inplace 印 writer，其餘印命令字的 basename），其後每行一個寫檔目標。
    cmdsegments.py piped    stdin 一條骨架，每個從管線吃輸入去執行的程式（xargs、parallel、sh、bash 等）印一行它前面的上游段。
    cmdsegments.py filters  stdin 指令原文，每個 awk、sed 指令印一行：read 或 unsafe、TAB、它的字。unsafe 是腳本會寫檔、會跑程式，或認不得。
    cmdsegments.py gitdirs <cwd>
                            stdin 一條骨架，每個 git push／commit 段印一行「子命令、指令裡寫的子命令字、別名展開後的指令、目標目錄、
                            --git-dir、生效的 git 環境變數（逗號分隔）、會不會從 work tree 收改動（commit 帶 -a、路徑等印 1，其餘空字串）、
                            --work-tree、前面有沒有 cd、chdir、pushd 以外的段（有印 1，命令替換本體裡的一律印 1，其餘空字串）、
                            那一段」，以 \x1f 分隔（欄位是空字串時 bash 的 read 才不會把欄位併掉），hooks/security-guard.sh 用。
                            子命令字不是內建命令時讀目標 repo 的別名：指向 push 或 commit 的印那一個，指向 subtree、send-pack、
                            http-push 的印 other（推不推送由 security-guard 讀展開判斷），指向 add 的印 add（security-guard 拿去查 env 檔），
                            ! 開頭的 shell 別名 push 與 commit 各印一行；展開是 git <子命令> <別名值的參數>，shell 別名是 ! 加上值；
                            不是別名時展開是空字串。讀別名的 git 指令失敗時以 1 結束；
                            要讀別名的目錄還不存在時只印那個目錄、以 3 結束。
                            同一條指令裡 git config 設的別名蓋過設定檔裡的（hook 執行時還沒寫進去）；
                            它的值讀不出時 push 與 commit 各印一行、目錄印空字串。
                            指令任何位置（含命令替換本體）出現 git_env 認得的寫法（GIT_DIR 等的賦值、匯出、set -a）時，
                            每一列的 git 環境變數欄都印它們、目錄印空字串，不追賦值作用在哪一段；
                            --git-dir 讀不出字面時目錄與 --git-dir 都印空字串；
                            --work-tree 讀不出字面時印 ?，沒有 --work-tree 時印空字串。
                            目標目錄從 cwd 起依序疊上前面的 cd、chdir、pushd 與這段自己的 -C；只在 &&、;、換行串起來的簡單指令裡
                            追段首的 cd，其餘有換目錄寫法的指令，以及變數、引號、~、-、glob、不以 /、./、../ 開頭的相對目錄、
                            兩個參數的 cd 與 pushd ±N，算不準就印空字串。
                            骨架要用 cmd-skeleton.pl --subshells 產生，命令替換裡的 cd 才不會被當成外層的 cd。

    cmdsegments.py gitcalls stdin 一條原始指令（不是骨架：自己跑 cmd-skeleton.pl --subshells --shell-only，直譯器的字串要讀原文），
                            把它讀成每個簡單指令一筆字列（simple_commands），每行印一筆，欄位以 \\x1f 分隔：
                            call、子命令、子命令之後的字（空白接起來）：每個 basename 是 git 的字，不管在不在命令字位置；
                            gopts、git 與子命令之間第一個 git 手冊沒列的全域選項：只給真的會跑的 git（命令字是 git，包括
                            xargs、watch、parallel 與 find -exec／-execdir／-ok／-okdir 帶起的，或後面有 push、commit、add）；只是當參數提到 git 的（grep -rn git --include=…）不給；
                            命令字是展開出來就是 git 的 ${…}、$(…)（${G:-git}、$(echo git)，見 EXPANDED_GIT）也給，這種只印 gopts、不印 call；
                            unreadable、子命令：命令字是 git、子命令那個字讀不出（變數、命令替換、程序替換、引號字串、萬用字元）；
                            unreadable、命令字：命令字是展開出來就是 git 的 ${…}、$(…)，後面的字有 push、commit 或 add；
                            stdin-shell、shell 名或 source、.：跑的指令文字讀不到（reads_stdin_commands）。shell 沒有 -c 字串，指令文字從
                            管線、<<<、程序替換（< <(…)、0< <(…)）或 -s 進來，位置參數是 -、/dev/stdin、<(…) 也算；source、. 的第一個參數是
                            <(…)、-、/dev/stdin，或沒有參數而 stdin 從管線、<<<、程序替換進來；從檔案讀（bash < x.sh）不算。
                            stdin 從哪來由 stdin_source 讀成一個值。shell 前面有 timeout、stdbuf 這類包裝指令也算；
                            interpreter、直譯器名：python、node、perl、ruby 的 -c／-e／-p／-E 字面字串或 heredoc 本體同時含 git 與
                            push、commit、add；
                            addexcludes、個數：原文 git add 的排除 pathspec 裡骨架收成 ''／"" 的有幾個（見 emptied_add_excludes），沒有就不印；
                            braces、原因：一個字的大括號展開超過 BRACE_LIMIT 個字，或要展開的字太長，只印這一行。
                            cmd-skeleton.pl 失敗時以 1 結束；writes、segment 遇到大括號讀不完也以 1 結束。
                            hooks/security-guard.sh 認 git 子命令只讀它。

    cmdsegments.py pushargs [別名展開]
                            stdin 一段 git push 指令，第一行印目標 remote（第一個非選項參數；沒有時是 --repo 的值，都沒寫是空字串），
                            第二行印 refspec 的個數（remote 之後的非選項參數），第三行起每行一個 refspec；
                            -o、--push-option、--receive-pack、--exec、--recurse-submodules 的值不算參數。
                            段裡的子命令是別名時，hooks/security-guard.sh 把 gitdirs 印的別名展開當參數傳進來：一般別名的值
                            接在指令列的參數前面一起讀；! 開頭的 shell 別名值是一條單純的 git push 指令（沒有 ; | & ( ) { } $ 反引號 < >）時
                            也這樣讀，其餘（函式、管線、串接）第一行印 !，第二行印 0。-o 的值不算參數：短選項群組裡第一個 o 之後還有字時那些字是它的值（-oo、-ox），
                            o 在群組最後時下一個字才是它的值（-uo x）；
                            長選項照 git 的規則可以縮成唯一前綴（--rep=、--push-opt）。
                            第一個全字的 -- 或 --end-of-options 之後沒有選項，剩下的字全是參數（-- -mo feat 的 remote 是 -mo）；
                            別名展開的字接在指令列前面，所以別名值裡的標記也算。
                            參數照 git 收到的字讀：重導向（2>/dev/null、> 檔名、origin>檔名 裡的 >檔名）不算參數，
                            引號外的反斜線跳脫照 bash 還原（-\-repo 是 --repo，\> 是字面的 >），單獨的 - 是參數不是選項。
                            讀不成一個字（跳脫的空白被照空白切開）時以非 0 結束。
                            hooks/security-guard.sh 用它決定要讀哪個 remote 的 push 設定、push 有沒有寫 refspec、refspec 的目的地。
    cmdsegments.py pushunlisted [別名展開]
                            stdin 與參數跟 pushargs 一樣，印第一個不在白名單的字（push_unlisted），都認得時印空行。
                            不是單純 git push 的 shell 別名也印空行，security-guard.sh 另外擋它。
    cmdsegments.py pushrecurse [別名展開]
                            stdin 與參數跟 pushargs 一樣，印最後一個 --recurse-submodules（含縮寫）的值，沒寫時印空行；
                            git 照最後一個算，沒寫時才讀 push.recurseSubmodules，那由 security-guard.sh 讀。

骨架只在引號值不含空白與 | & ; < > ( ) 時去掉引號留下內容，其餘換成空引號，所以這裡看到的運算子都是真的。
shortcut: 只認 >、>>、tee、cp、mv、git mv、sed -i 的目的地；install、ln、rsync 與直譯器自己開檔寫入認不得，等真的有人用這些繞過再補。
"""
from __future__ import annotations

import bisect
import functools
import os
import re
import shlex
import subprocess
import sys

# 這些重導向裡的 & 與 | 不切段；\>| 的 > 是跳脫的字面字元，後面的 | 才是管線
REDIRECT_GLUED = re.compile(r"\d*>&\d*-?|&>>?|\d*<&\d*-?|(?<!\\)>\|")
SPLIT = re.compile(r"&&|\|\||;|\||&|\n|\(|\)")
# 寫檔：>file、>>file、1>file、&>file、>|file，與 >&file（目標不是數字或 - 才是檔案，>&2 是 fd 複製）
REDIRECT = re.compile(r"(?:\d*|&)>>?\|?\s*([^\s<>&|;()]+)|>&(?!\d+(?:\s|$|[;&|)])|-)([^\s<>&|;()]+)")
# 以重導向符號開頭的 token：<file、<<EOF（骨架留下 heredoc 的開頭，本體已拿掉）、<<<、>、>>、>&、>|、&>、2>&1。
# 符號後面沒字時，下一個 token 是它的目標
REDIRECT_OP = re.compile(r"\d*(?:<<<|<<-?|<&|<>|<|>>|>&|>\||>|&>>|&>)")
PLACEHOLDERS = str.maketrans("&|", "\0\1")
RESTORE = str.maketrans("\0\1", "&|")
SPLIT_SUBST = " X "     # 切段時外層留一個獨立的 token
WRITE_SUBST = "$S"      # 找寫檔目標時黏在路徑上：$S/a.test.ts 的目錄含 $，呼叫者會當成讀不到
COMMAND_PREFIXES = ("command", "env", "sudo", "exec", "nohup", "time", "noglob", "nocorrect", "-")
SED_IN_PLACE = re.compile(r"-[A-Za-z]*i.*|--in-place(=.*)?")
SED_BARE_IN_PLACE = re.compile(r"-[A-Za-z]*i")
# 一眼看得出是 sed 腳本的字：可帶位址（行號、$、/re/）與 !，接 s 或 y 替換，或單字母命令。檔名（.env、app.yml）對不上
SED_SCRIPT_SHAPE = re.compile(r"(?:[0-9$]+(?:,[0-9$]+)?|/[^/]*/)?!?(?:[sy]([^\w\s\\]).*\1.*\1[A-Za-z0-9]*|[dpqgGhHxnNDPl=])")
# -e、-f 前面可以併不吃值的短選項（-ne）；-i 後面的字是備份副檔名，所以 i 不在裡面。長選項可以縮成前綴（--expr=）
SED_SCRIPT_FLAG = re.compile(r"(?:-[nErsuz]*[ef]|--(?:e[a-z]*|fi[a-z]*)(?==|$))=?(?P<value>.*)")
YQ_IN_PLACE = re.compile(r"-[A-Za-z]*i[A-Za-z]*|--in-?place(=.*)?")
AWK_IN_PLACE = re.compile(r"(-i|--include=)?inplace(\.awk)?")
SED_SCRIPT_FILE = re.compile(r"-[nErsuz]*f|--fi")
SED_ADDRESS = r"(?:\d+(?:~\d+)?|\$|[+~]\d+|/(?:\\.|[^/\\\n])*/I?)"
SED_COMMAND = (r"(?:%s(?:,%s)?\s*)?(?:!\s*)?(?:[pPdDnNgGhHxl={}]|[qQ]\d*|s(?P<d>[^\w\s\\])(?:\\.|(?!(?P=d))[^\\])*(?P=d)(?:\\.|(?!(?P=d))[^\\])*(?P=d)[gpIiMm0-9]*)"
               % (SED_ADDRESS, SED_ADDRESS))
# 每個命令後面接 ; 、換行、} 或結尾；{ 後面可以直接接下一個命令
SED_READS = re.compile(r"(?:[\s;]*%s(?:(?=[\s;}]|$)|(?<=\{)))*[\s;]*" % SED_COMMAND)
AWK_SEPARATOR = re.compile(r"-F")
AWK_SAFE_FLAG = re.compile(r"-v|--$")
# print 後面任何單獨的 | 都算接到別的程式（|| 不算）；@ 是 gawk 的間接呼叫與 @load
AWK_WRITES = re.compile(r">|@|\bsystem\s*\(|\|\s*(?:\"|&|getline)|\bprint[\s\S]*?(?<!\|)\|(?!\|)")
FILTER_OPERATOR = re.compile(r"[();<>|&\n]+")
# cp、mv 把目的資料夾寫在前面：-t 夾、-vt夾、--target-directory=夾（長選項可以縮成前綴）
TARGET_FLAG = re.compile(r"(?:-[A-Za-su-z]*t|--t[a-z-]*(?==|$))=?(?P<value>.*)")
# 從標準輸入讀到什麼就執行什麼，或拿它當參數去跑別的程式
STDIN_EXECUTORS = ("xargs", "parallel", "sh", "bash", "zsh", "dash", "ksh")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\+?=")
GIT_VALUED = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--exec-path", "--attr-source")
GIT_TARGETED = ("push", "commit")
# 別名鏈走到這些子命令時 gitdirs 印一列 other，展開交給 hooks/security-guard.sh 判斷是不是推送（subtree split 不是）
OTHER_PUSHERS = ("subtree", "send-pack", "http-push")
OTHER_PUSH = "other"
# 能當 git 別名查的字；骨架裡的引號、變數與路徑不是別名名
ALIAS_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*")
# 別名值裡讓 git 改讀另一個 repo 的全域選項
MOVING_OPTIONS = ("-C", "--git-dir", "--work-tree")
# 一次性別名與 include 的設定鍵，跟 hooks/_git-re.sh 的 GIT_INJECT_KEY 同一組
INJECT_KEY = re.compile(r"(?i)alias\.|include(if\.[^=]*)?\.path")
# 生效時 git 讀的 HEAD、index 或 work tree 就不是 -C 算出的那個 repo（跟 hooks/openspec-commit-gate.sh 擋的一致）
GIT_ENV = {"GIT_DIR", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"}
GIT_ENV_NAME = re.compile(r"(?<![A-Za-z0-9_])(%s)(?![A-Za-z0-9_])" % "|".join(sorted(GIT_ENV)))
EXPORTERS = ("export", "declare", "typeset", "readonly", "local")
# 匯出指令讀得出名字的參數：NAME、NAME=值、NAME+=值
EXPORT_ARG = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)(?:\+?=.*)?")
# env 欄裡代替變數名的記號：匯出的參數讀不出名字（export "$V"、export $(…)），或之後每個賦值都會匯出
UNREADABLE_EXPORT = "an export whose variable name cannot be read (讀不出變數名)"
ALLEXPORT = "set -a"
# 命令字是 source、.、eval、trap 的段：讀進的檔或文字可能設定 git 環境變數或 GIT_CONFIG_*，hook 讀不到內容
RUNS_TEXT_ENV = "source, ., eval or trap, whose file or text can set git environment variables or GIT_CONFIG_* (run it as its own command)"
COMMAND_P_FLAG = re.compile(r"-p+")
# commit 訊息的命令替換只用這些命令時不改 index 或 work tree（-m "$(cat <<'EOF' … EOF)"）。只認寫在段首的字本身：
# 別的路徑（./cat）、NAME= 前綴（PATH=./bin cat）或 env、command 等前綴都可能跑到別的程式
MESSAGE_COMMANDS = frozenset(f"{d}{c}" for d in ("", "/bin/", "/usr/bin/") for c in ("cat", "echo", "printf"))
# bash 的 -P、-L、-e、-@ 與 zsh 的 -q、-s 都不改目標目錄
CD_FLAGS = re.compile(r"-[PLeqs@]+|--")
# pushd +N、-N 的目標在目錄堆疊裡，hook 看不到
STACK_POSITION = re.compile(r"[+-]\d+")
# 出現在指令裡任何位置都可能換目錄的字；只有段首字面的 cd、chdir（zsh 的 cd）、pushd 會照著追
DIR_WORDS = ("cd", "chdir", "pushd", "popd")
TRACKED_CD = ("cd", "chdir", "pushd")
# 當命令字時執行任意文字，換不換目錄看執行期
RUNS_TEXT = ("eval", "source", ".")
# 段開頭的 shell 關鍵字與 builtin：後面接的才是真的命令字
SHELL_KEYWORDS = ("if", "then", "elif", "else", "while", "until", "do", "!", "{", "builtin")
# 段以這些開頭就是複合指令的一部分，裡面的 cd 執不執行看條件
COMPOUND_WORDS = SHELL_KEYWORDS + ("fi", "done", "case", "esac", "for", "select", "}", "function", "repeat", "foreach", "end", "coproc")
# 只用這些串起來的指令，每個 cd 執不執行都看得出來
TRACKED_OPS = ("", "&&", ";", "\n")
INDEX_WRITERS = frozenset(("add", "rm", "mv", "reset", "checkout", "restore", "stash", "apply", "update-index", "read-tree", "commit", "merge", "cherry-pick", "revert",
                           "pull", "rebase", "switch", "am", "sparse-checkout", "submodule"))
# 只讀輸入、沒有寫檔寫法的指令；sort -o、uniq 的第二個參數、sed -i、awk 的 print > f 會寫檔，所以不在這裡。
# less、more 會照 LESSOPEN 這類環境變數跑別的指令，export 可以寫在前面的段，所以也不在這裡
READ_ONLY_PIPE = frozenset(("cat", "head", "tail", "grep", "egrep", "fgrep", "wc", "cut", "tr", "nl"))
# 寫出去的重導向（運算子, 目標）。>& 與 &> 後面接檔名一樣寫檔，<> 以讀寫開檔
OUTPUT_REDIRECT = re.compile(r"(&>>?|\d*(?:>>|>\||<>|>&|>))\s*([^\s;&|<>]*)")
# 寫到這些目標不會改 work tree；>& 後面的數字與 - 是複製或關掉 fd
SINK_TARGETS = ("/dev/null", "/dev/stdout", "/dev/stderr")
FD_TARGET = re.compile(r"\d+-?|-")
# 管線裡的段可以是複合指令的開頭或結尾；這些字開頭的段把層數加一、減一
GROUP_OPENERS = ("{", "if", "while", "until", "for", "case", "select")
GROUP_CLOSERS = ("}", "fi", "done", "esac")
STATEMENT_BREAKS = (";", "\n")
# heredoc 本體餵給這些程式時，骨架整段保留本體（跟 hooks/cmd-skeleton.pl 的 $EXECUTOR 同一份），本體的字會被當成外層的段
EXECUTOR = re.compile(r"\b(?:bash|sh|zsh|dash|ksh|eval|source|psql|mysql|sqlite3|ssh|python[0-9]?|node|perl|ruby)\b")
# 骨架把含空白、$ 或運算子字元的引號字串收成 "" 或 ''、命令替換收成 $S、目錄位置的跳脫留著反斜線：這些字元在就讀不出真的路徑
UNREADABLE_DIR = re.compile(r"[$`\"'\\*?\[{]")
UNREADABLE_WORD = re.compile(r"[$`\"'\\]")
# --work-tree 讀不出字面時印的值；resolve_dir 讀得出的路徑不含 ?，不會跟它撞
UNREADABLE_WORK_TREE = "?"
# 已知不從 work tree 收改動的 git commit 選項：吃下一個 token 當值的、不吃值的。其餘選項（--all、-a、--include、--only、--patch、
# --interactive、--pathspec-from-file，以及不認得的與縮寫）都當成會收 work tree，git 新增的選項只會多掃不會漏。
# --untracked-files 與 --gpg-sign 的值是選用的，只能用 = 寫，所以放在不吃值的那組
COMMIT_VALUED = ("--message", "--file", "--author", "--date", "--trailer", "--reuse-message", "--reedit-message",
                 "--fixup", "--squash", "--template", "--cleanup")
COMMIT_FLAGS = ("--amend", "--no-verify", "--verify", "--signoff", "--no-signoff", "--allow-empty", "--allow-empty-message",
                "--no-edit", "--edit", "--dry-run", "--verbose", "--quiet", "--reset-author", "--no-post-rewrite",
                "--status", "--no-status", "--untracked-files", "--gpg-sign", "--no-gpg-sign")
COMMIT_SHORT_VALUED = "mFcCt"     # 這個字之後的部分是值；後面沒字時下一個 token 是值
COMMIT_SHORT_OPTIONAL = "uS"      # 這個字之後的部分是選用的值，不吃下一個 token
COMMIT_SHORT_FLAGS = "vqsnez"


def matching_paren(text: str, open_index: int) -> int:
    """text[open_index] 是 (，回與它配對的 ) 的位置；沒配對到回最後一個字元。"""
    depth = 0
    for i in range(open_index, len(text)):
        if text[i] == "(":
            depth += 1
        elif text[i] == ")":
            depth -= 1
            if depth == 0:
                return i
    return len(text) - 1


def lift_substitutions(text: str, repl: str, openers: list[str] | None = None) -> tuple[str, list[str]]:
    """把 $(…)、反引號、<(…)、>(…) 的內容拆出來，外層換成 repl。回 (外層, 內層文字們)。
    $((…)) 以 )) 結尾才是算術：本體裡的命令替換照拆，算術本身換成 repl；不以 )) 結尾的（$((cmd) )）是 $( 加子 shell，整個當命令替換。
    給了 openers 時，跟內層文字同順序記下每個本體的開頭：程序替換是 <( 或 >(，命令替換與反引號是 $(。"""
    outer, inner, i = [], [], 0
    found_openers = [] if openers is None else openers
    while i < len(text):
        if text[i] == "\\":
            outer.append(text[i:i + 2])   # 跳脫：下一個字元是字面字元，不是命令替換的開頭
            i += 2
        elif text.startswith("$((", i):
            end = matching_paren(text, i + 1)
            if end - 1 > i + 2 and text[end - 1] == ")":
                _, found = lift_substitutions(text[i + 3:end - 1], repl, found_openers)
                inner += found
            else:
                inner.append(text[i + 2:end])
                found_openers.append("$(")
            outer.append(repl)
            i = end + 1
        elif text.startswith("$(", i) or text.startswith("<(", i) or text.startswith(">(", i):
            end = matching_paren(text, i + 1)
            inner.append(text[i + 2:end])
            found_openers.append(text[i:i + 2])
            outer.append(repl)
            i = end + 1
        elif text[i] == "`":
            # 本體裡的 \`、\\、\$ 是跳脫，要還原才是內層真正的文字（內層的反引號再由遞迴拆）
            body, j = [], i + 1
            while j < len(text) and text[j] != "`":
                if text[j] == "\\" and text[j + 1:j + 2] in ("`", "\\", "$"):
                    body.append(text[j + 1])
                    j += 2
                else:
                    body.append(text[j])
                    j += 1
            inner.append("".join(body))
            found_openers.append("$(")
            outer.append(repl)
            i = j + 1
        else:
            outer.append(text[i])
            i += 1
    return "".join(outer), inner


def split_text(text: str, repl: str) -> list[str]:
    outer, inner = lift_substitutions(text, repl)
    protected = REDIRECT_GLUED.sub(lambda m: m.group(0).translate(PLACEHOLDERS), outer)
    segments = [p.translate(RESTORE).strip() for p in SPLIT.split(protected) if p.strip()]
    for body in inner:
        segments += split_text(body, repl)
    return segments


def positional(tokens: list[str], markers: tuple[str, ...] = ("--",)) -> list[str]:
    """不以 - 開頭的字；第一個標記字之後的字全是參數，以 - 開頭的也是。"""
    end = next((i for i, t in enumerate(tokens) if t in markers), len(tokens))
    return [t for t in tokens[:end] if not t.startswith("-")] + tokens[end + 1:]


def target_dirs(tokens: list[str]) -> list[str]:
    """cp、mv 用 -t 指定的目的資料夾；值沒黏著就是下一個字。"""
    found = []
    for t, after in zip(tokens, tokens[1:] + [""]):
        m = TARGET_FLAG.fullmatch(t)
        if m:
            found.append(m.group("value") or after)
    return [d for d in found if d]


def sed_files(tokens: list[str]) -> list[str]:
    """sed -i 改寫的檔：-e／-f 帶的值是腳本（值可以黏在後面：-es/a/b/、--expression=…），沒有 -e／-f 時第一個參數是腳本，其餘都是檔。
    緊接在 -i（或結尾是 i 的合併旗標）後面的空字串分不出意思：可能是 BSD sed 的備份後綴，也可能是骨架換掉的、含空白或 $ 的腳本
    （sed -i "s/a/$V/" .env 的骨架是 sed -i "" .env）。有 -e／-f 時它一定是後綴；沒有時（design D16）它不是寫檔目標，
    下一個不是選項的字長得像 sed 腳本（s/a/b/、/re/d、1d）就是腳本，否則取兩種讀法的聯集：後面每個不是選項的字都當寫檔目標，寧可多擋。"""
    files, scripted, skip, prev, ambiguous = [], False, False, "", False
    for t in tokens:
        if skip:
            skip = False
        elif t in ('""', "''") and SED_BARE_IN_PLACE.fullmatch(prev):
            ambiguous = True
        else:
            m = SED_SCRIPT_FLAG.fullmatch(t)
            if m:
                scripted, skip = True, not m.group("value")
            elif not t.startswith("-"):
                files.append(t)
        prev = t
    if scripted:
        return files
    if ambiguous and not (files and SED_SCRIPT_SHAPE.fullmatch(files[0])):
        return files
    return files[1:]


def rewrites_in_place(word: str, tokens: list[str]) -> bool:
    """yq -i、awk -i inplace：平常只讀的命令帶了就地改寫的選項。"""
    if word == "yq":
        return any(YQ_IN_PLACE.fullmatch(t) for t in tokens)
    return word in ("awk", "gawk") and any(AWK_IN_PLACE.fullmatch(t) for t in tokens)


def sed_only_reads(args: list[str]) -> bool:
    """sed 的腳本全由認得的讀取命令組成（p、d、q、=、n、g、h、x、l、s 不帶 w 或 e）。w、e、-f 與認不得的都回 False。"""
    scripts, rest, want = [], [], False
    for t in args:
        m = SED_SCRIPT_FLAG.fullmatch(t)
        if want:
            scripts.append(t)
            want = False
        elif m and SED_SCRIPT_FILE.match(t):
            return False
        elif m and m.group("value"):
            scripts.append(m.group("value"))
        elif m:
            want = True
        elif not t.startswith("-"):
            rest.append(t)
    return all(SED_READS.fullmatch(s) for s in scripts or rest[:1])


def awk_only_reads(args: list[str]) -> bool:
    """awk 的程式沒有輸出到檔、沒有跑別的程式。程式在檔裡（-f）或選項認不得時回 False；比較用的 > 也當成輸出，只會多擋。"""
    skip = False
    for t in args:
        if skip or AWK_SEPARATOR.match(t):
            skip = t == "-F"
        elif t.startswith("-") and not AWK_SAFE_FLAG.match(t):
            return False
        elif AWK_WRITES.search(t):
            return False
    return True


def filter_commands(raw: str) -> list[str]:
    """原文（不是骨架，腳本在引號裡）的每個 awk、sed 指令一行：read 或 unsafe、TAB、它的字。
    讀不出引號時 raise ValueError。"""
    lex = shlex.shlex(raw, posix=True, punctuation_chars="();<>|&\n")
    lex.whitespace, lex.whitespace_split, lex.commenters = " \t\r", True, ""
    found, words = [], []
    for token in list(lex) + [";"]:
        if not FILTER_OPERATOR.fullmatch(token):
            words.append(token)
        elif not set(token) & set("();|\n") and set(token) & set("<>"):
            continue    # 重導向不分段：sed … < 檔 的檔還是這個指令讀的
        else:
            words = strip_prefixes(words)
            name = words[0].rsplit("/", 1)[-1] if words else ""
            if name in ("awk", "sed"):
                only_reads = (sed_only_reads if name == "sed" else awk_only_reads)(words[1:])
                found.append("%s\t%s" % ("read" if only_reads else "unsafe", " ".join(words).replace("\n", " ")))
            words = []
    return found


def piped_to_exec(text: str) -> list[str]:
    """餵給 xargs、parallel、sh 這類程式的上游：同一條管線裡排在它前面的段，一個這種程式一行。
    上游帶命令替換時本體分不出是哪一段的，整條指令的本體都算上游，只會多擋。"""
    outer, inner = lift_substitutions(text, WRITE_SUBST)
    found, upstream = [], []
    for _, seg, after in split_with_ops(outer):
        tokens = stripped_tokens(seg)
        if upstream and tokens and tokens[0].rsplit("/", 1)[-1] in STDIN_EXECUTORS:
            fed = " | ".join(upstream)
            found.append(" ".join([fed] + (inner if WRITE_SUBST in fed else [])).replace("\n", " "))
        upstream = upstream + [seg] if after == "|" else []
    for body in inner:
        found += piped_to_exec(body)
    return found


def git_subcommand_args(tokens: list[str]) -> tuple[str, list[str]]:
    """git 之後略過全域選項（-C、-c 等帶一個值），回 (子命令, 子命令之後的 token)。"""
    i = 1
    while i < len(tokens) and tokens[i].startswith("-"):
        i += 2 if tokens[i] in GIT_VALUED else 1
    if i >= len(tokens):
        return "", []
    return tokens[i], tokens[i + 1:]


PUSH_VALUE_LONG = ("repo", "push-option", "receive-pack", "exec", "recurse-submodules")
SHELL_OPERATORS = re.compile(r"[;|&(){}$`<>\n]")
# 讀得成一個字：每個反斜線後面都有字元；最後單獨一個反斜線是跳脫的空白被照空白切斷了
ESCAPED_WORD = re.compile(r"(?:\\.|[^\\])*")
# 第一個沒跳脫的 < 或 > 之前的部分
BEFORE_REDIRECT = re.compile(r"(?:\\.|[^\\<>])*")
# 重導向符號前面不算參數的部分：fd 數字、{名字}，或空的
REDIRECT_FD = re.compile(r"\d*|\{[A-Za-z_][A-Za-z0-9_]*\}")
ESCAPE = re.compile(r"\\(.)")


def long_value_option(name: str) -> str:
    """git 的長選項可以縮成唯一前綴；name 是 -- 後面、= 前面的字，回它對到的吃值選項，對不到或不唯一回空字串。"""
    hits = [option for option in PUSH_VALUE_LONG if option.startswith(name)]
    return hits[0] if len(hits) == 1 else ""


def git_words(tokens: list[str], strict: bool = True, unescape: bool = True) -> list[str]:
    """骨架 token 換成 bash 交給程式的字：拿掉重導向（符號後面沒字時連下一個 token），引號外的 \\X 還原成 X。
    跳脫的 \\< \\> 是字面字元，不是重導向。讀不成一個字時 raise ValueError：最後單獨一個反斜線，
    或兩位以上的數字直接接重導向（12>f 在 bash 是 fd、在 zsh 是參數）。
    strict 為 False 時不報錯：讀不成的字換成 ""，跟骨架收掉的引號字串同一個記號；數字照 bash 當 fd。
    unescape 為 False 時跳脫留著：gitdirs 靠目錄裡的反斜線認出讀不出的路徑。"""
    keep = (lambda w: ESCAPE.sub(r"\1", w)) if unescape else (lambda w: w)
    words, i = [], 0
    while i < len(tokens):
        token = tokens[i]
        if not ESCAPED_WORD.fullmatch(token):
            if not strict:
                words.append('""')
                i += 1
                continue
            raise ValueError("pushargs: 讀不出一個字（跳脫的空白）：%r" % token)
        pos = BEFORE_REDIRECT.match(token).end()
        if pos == len(token):
            words.append(keep(token))
            i += 1
            continue
        # &>file 的 & 是符號的一部分，它前面不能寫 fd，所以 2&>file 的 2 是參數
        both = token[pos] == ">" and token[pos - 1:pos] == "&" and ESCAPED_WORD.fullmatch(token[:pos - 1])
        pos -= bool(both)
        before = token[:pos]
        if strict and not both and before.isdigit() and len(before) > 1:
            raise ValueError("pushargs: bash 與 zsh 對重導向前的數字讀法不同：%r" % token)
        if before and (both or not REDIRECT_FD.fullmatch(before)):
            words.append(keep(before))     # origin>/dev/null：bash 先切出 origin 這個字
        op = REDIRECT_OP.match(token, pos)
        i += 2 if op.end() == len(token) else 1
    return words


def git_word_args(text: str) -> tuple[str, list[str]]:
    """一段指令裡第一個 git 字之後的 (子命令, 子命令之後的字)；沒有 git 字時回 ("", [])。"""
    tokens = git_words(command_tokens(text))
    start = next((i for i, t in enumerate(tokens) if t.rsplit("/", 1)[-1] == "git"), None)
    return ("", []) if start is None else git_subcommand_args(tokens[start:])


def shell_alias_push_args(text: str) -> list[str] | None:
    """! 開頭的 shell 別名去掉 ! 之後的值；值是一條單純的 git push 指令時回 push 之後的 token，其餘回 None。"""
    if SHELL_OPERATORS.search(text):
        return None
    # 沒有 $、反引號與運算子時，shlex.split 去掉引號後就是 shell 交給 git 的字
    tokens = strip_prefixes(shlex.split(text))
    if not tokens or tokens[0].rsplit("/", 1)[-1] != "git":
        return None
    sub, rest = git_subcommand_args(tokens)
    return rest if sub == "push" else None


def push_words(segment: str, expansion: str) -> list[str] | None:
    """push 段裡 push 之後的字，別名值的參數接在前面；不是單純 git push 的 shell 別名回 None。"""
    sub, rest = git_word_args(segment)
    if sub == "":
        raise ValueError("pushargs: 段裡沒有 git 字：%r" % segment)
    if expansion.startswith("!"):
        if not re.search(r"\bpush\b", expansion):
            return []    # gitdirs 對每個 shell 別名都印 push 一列，值裡沒有 push 字的別名推不出東西
        alias_rest = shell_alias_push_args(expansion[1:])
        return None if alias_rest is None else alias_rest + rest
    if expansion:
        # alias_subcommands 用 shlex.join 組出展開，照 shell 規則切才會去掉引號
        return git_subcommand_args(shlex.split(expansion))[1] + rest
    return rest


def push_parts(words: list[str]) -> list[tuple[str, str]]:
    """push 之後的字照 git 的讀法分成 (種類, 字)：arg 是 remote 或 refspec，flag 是不帶值的選項（含 --x=值 裡 pushargs 不認得的 x），
    其餘種類是帶值選項的名字，字是它的值。"""
    parts, i = [], 0
    while i < len(words):
        word = words[i]
        i += 1
        if word in ("--", "--end-of-options"):
            return parts + [("arg", w) for w in words[i:]]
        if word.startswith("--"):
            name, has_value, value = word[2:].partition("=")
            option = long_value_option(name)
        elif word.startswith("-") and word != "-":
            # 短選項群組裡第一個 o 吃掉它後面的字當值，o 在群組最後時才吃下一個字
            flags, has_o, value = word[1:].partition("o")
            option, has_value = "push-option" if has_o else "", value
            if flags:
                parts.append(("flag", "-" + flags))
            if not option:
                continue
        else:
            parts.append(("arg", word))
            continue
        if not option:
            parts.append(("flag", word))
        elif has_value:
            parts.append((option, value))
        else:
            parts.append((option, words[i] if i < len(words) else ""))
            i += 1
    return parts


def push_args(segment: str, expansion: str) -> list[str]:
    """push 段的 [目標 remote, refspec 個數, refspec…]，見模組說明的 pushargs。"""
    words = push_words(segment, expansion)
    if words is None:
        return ["!", "0"]
    parts = push_parts(words)
    args = [word for kind, word in parts if kind == "arg"]
    # git 的規則：指令列的 remote 參數優先，沒有才用 --repo
    if args:
        return [args[0], str(len(args) - 1), *args[1:]]
    return [next((word for kind, word in reversed(parts) if kind == "repo"), ""), "0"]


PUSH_FLAG = re.compile(r"-[unvq]+|--(?:set-upstream|dry-run|verbose|quiet|porcelain|force-if-includes|follow-tags|force-with-lease(?:=.*)?)")
# 字面的 refspec：沒有 shell 會展開的字元（開頭的 ~、= 也會），也沒有 @{…}；單獨的 @ 是 HEAD 的別名，看不出推哪個分支。
# 來源可以是 HEAD~1、HEAD^。萬用字元只准在 refs/tags/ 底下，那裡的來源與目的地都不是分支
PUSH_REF = re.compile(r"""(?!\+?@$|[~=])\+?[^\s$`*?\[{}"'\\:]*(?::[^\s$`*?\[{}"'\\:~^]+)?|\+?refs/tags/[A-Za-z0-9._/*-]+(?::refs/tags/[A-Za-z0-9._/*-]+)?""")
# 選項的值裡 shell 會展開成好幾個字的寫法：變數、命令替換、{a,b} 與 {a..b}；多出來的字會變成 remote 與 refspec。
# 萬用字元不在這裡看：骨架已經去掉引號，分不出 'x*' 與 x*，由 hooks/security-guard.sh 讀 --shell-only 的骨架擋
EXPANDS = re.compile(r"[$`]|\{.*(?:,|\.\.).*\}")
# push 選項裡指定遠端執行哪個程式來收推送的
REMOTE_PROGRAM = ("receive-pack", "exec")


def push_unlisted(segment: str, expansion: str) -> str:
    """push 段裡第一個不在白名單的字：refspec 不是 PUSH_REF、旗標不是 PUSH_FLAG，或選項的值會展開成好幾個字；都認得時回空字串。
    --receive-pack 與 --exec（含縮寫）不管值是什麼都回選項名本身，例如 --receive-pack。
    remote 由 hooks/security-guard.sh 的 deny_config_push_target 檢查，這裡略過。"""
    words = push_words(segment, expansion)
    args = 0
    for kind, word in push_parts(words or []):
        if kind in REMOTE_PROGRAM:
            return "--" + kind
        if kind == "arg":
            args += 1
            listed = args == 1 or PUSH_REF.fullmatch(word)
        elif kind == "flag":
            listed = PUSH_FLAG.fullmatch(word) and not EXPANDS.search(word)
        else:
            listed = not EXPANDS.search(word)
        if not listed:
            return word
    return ""


def push_recurse(segment: str, expansion: str) -> str:
    """push 段（別名值的參數接在前面）最後一個 --recurse-submodules 的值；沒寫時回空字串。"""
    values = [word for kind, word in push_parts(push_words(segment, expansion) or []) if kind == "recurse-submodules"]
    return values[-1] if values else ""


def command_tokens(segment: str) -> list[str]:
    """照空白切（骨架裡引號內有空白、$ 或運算子字元的字串已換成 ""、其餘已去掉引號，所以照空白切就是 token），去掉前綴。"""
    return strip_prefixes(segment.split())


def strip_prefixes(tokens: list[str]) -> list[str]:
    """去掉命令字前的 NAME=值 與 command、env、sudo 等前綴。"""
    while tokens and (ASSIGNMENT.match(tokens[0]) or tokens[0] in COMMAND_PREFIXES):
        word, tokens = tokens[0], tokens[1:]
        if word in ("command", "time"):
            # command -p、time -p（可重複）與 -- 後面才是命令字；command -v、-V 只印說明，留著
            while tokens and COMMAND_P_FLAG.fullmatch(tokens[0]):
                tokens = tokens[1:]
            if tokens[:1] == ["--"]:
                tokens = tokens[1:]
    return tokens


def bsd_positional(words: list[str]) -> list[str]:
    """macOS 的讀法：選項到第一個不是選項的字或 -- 為止，之後的字全是檔名，以 - 開頭的也是。"""
    start = next((i for i, w in enumerate(words) if w in ("-", "--") or not w.startswith("-")), len(words))
    return words[start + (words[start:start + 1] == ["--"]):]


def copy_targets(args: list[str]) -> list[str]:
    """cp、mv 寫到的路徑：最後一個參數；它是目錄時（來源不只一個，或結尾是 /）再加上每個來源放進去的路徑。
    來源只有一個、結尾不是 / 時看不出目標是不是既有目錄（同一條指令可能先 mkdir），來源檔名不分大小寫含 .env，
    或讀不全（引號、變數、命令替換：cp "$ENV_SRC" dist）時，目標本身與 <目標>/<來源檔名> 兩種都算；讀不全的來源檔名寫成 $S，
    grant-gate 只拿它去比 env（指令提到 env 才擋），不走引號檔名對測試檔與狀態檔的判斷，那些是給寫出來的目標用的。只含 env 的（test_env.py）不算，否則改名測試檔會多出一個像測試目錄的目標。
    shortcut: 只有檔名提到 env 或讀不全的來源才多算放進目錄的讀法（帶萬用字元的來源看 env），cp a.test.ts tests/a.test.ts、
    cp src/*.txt out/ 不加；萬用字元沒寫出 env 的（cp config/* deploy/ 帶走 prod.env）靠 .gitignore，真的有人這樣寫 env 檔再補。"""
    target, sources = args[-1], args[:-1]
    names = [source.rstrip("/").rsplit("/", 1)[-1] for source in sources]
    single = len(sources) == 1 and not target.endswith("/")
    names = [WRITE_SUBST if single and ".env" not in name.lower() and re.search(r"[\"'$`]", name) else name
             for name in names
             if ("env" in name.lower() if re.search(r"[*?\[]", name)
                 else not single or ".env" in name.lower() or re.search(r"[\"'$`]", name))]
    return [target] + [target.rstrip("/") + "/" + name for name in names]


def segment_command(segment: str) -> tuple[str, list[str]]:
    """回 (命令種類, 寫檔目標們)。cp、mv、tee、git mv、sed -i、yq -i、awk -i inplace 的種類是 writer，其餘是命令字的 basename，空段是空字串。
    cp、mv、tee 的目標是 macOS 與 Linux 兩種選項讀法的聯集，所以 cp a b -f 印 b 與 -f；不看平台，只會多查。
    留在目標裡的 "" 代表骨架拿掉了一塊，或是跳脫的空白讓這個字讀不全，呼叫者看到引號就知道這個路徑讀不全。"""
    targets = [m.group(1) or m.group(2) for m in REDIRECT.finditer(segment)]
    words = [w for word in command_words(git_words(segment.split(), strict=False)) for w in expand_braces(word)]
    if not words:
        return "", targets
    word, rest = words[0].rsplit("/", 1)[-1], words[1:]
    if word in ("tee", "cp", "mv"):
        readings = [positional(rest), bsd_positional(rest)]
        if word != "tee":
            readings = [target_dirs(rest)] + [copy_targets(args) for args in readings if len(args) >= 2]
        return "writer", targets + list(dict.fromkeys(target for args in readings for target in args))
    if word == "sed" and any(SED_IN_PLACE.fullmatch(t) for t in rest):
        return "writer", targets + sed_files(rest)
    if rewrites_in_place(word, rest):
        return "writer", targets + positional(rest)
    if word == "git":
        sub, rest = git_subcommand_args(words)
        args = positional(rest, ("--", "--end-of-options"))
        if sub == "mv":
            return "writer", targets + (args[-1:] if len(args) >= 2 else [])
    return word, targets


def resolve_dir(base: str | None, arg: str, physical: bool) -> str | None:
    """arg 疊在 base 上的目錄；arg 讀不出真的路徑，或是相對路徑而 base 已經算不準，回 None。
    git -C 與 cd -P 照實體路徑走（symlink 的 x/.. 是 symlink 目標的上一層），一般的 cd 照字面化簡 ..。"""
    if arg == "-" or arg.startswith("~") or UNREADABLE_DIR.search(arg) or (base is None and not os.path.isabs(arg)):
        return None
    base = base or "/"
    joined = os.path.join(base, arg)
    return os.path.realpath(joined) if physical else os.path.normpath(joined)


def cd_target(base: str | None, args: list[str]) -> str | None:
    """cd、chdir、pushd 之後的目錄。兩個參數的 cd（PWD 字串替換）、pushd ±N，以及不是 .、..、不以 /、./、../ 開頭的
    相對目錄（bash 會先找 CDPATH）都要看 hook 讀不到的 shell 狀態，回 None。"""
    physical = False
    while args and CD_FLAGS.fullmatch(args[0]):
        flag, args = args[0], args[1:]
        if flag == "--":
            break
        physical = physical or "P" in flag
    if len(args) != 1 or STACK_POSITION.fullmatch(args[0]):
        return None
    arg = args[0]
    if not (os.path.isabs(arg) or arg in (".", "..") or arg.startswith(("./", "../"))):
        return None
    return resolve_dir(base, arg, physical)


def one_shell_cd(tokens: list[str]) -> bool:
    """只有一種 shell 認得的換目錄寫法：chdir 與 -q、-s（bash 沒有），-e、-@（zsh 不認），以及帶旗標的 pushd
    （bash 的 pushd 一個 CD_FLAGS 都不認，-P、-L 也不認）。另一種 shell 下切換失敗，
    指令接著在原目錄跑，所以只有 && 之後的段確定換過目錄。"""
    if tokens[0] == "chdir":
        return True
    for t in tokens[1:]:
        if t == "--" or not CD_FLAGS.fullmatch(t):
            return False
        if tokens[0] == "pushd" or t.strip("-PL"):
            return True
    return False


class AliasReadError(Exception):
    """讀 git 內建命令清單、別名清單或別名的值失敗。"""


class MissingDirError(AliasReadError):
    """要讀別名的目錄在 hook 執行時還不存在（git clone u d && cd d && git lfs pull）。"""

    def __init__(self, directory: str):
        super().__init__("cannot read git aliases: %s does not exist yet" % directory)
        self.directory = directory


def run_git(args: list[str]) -> str:
    proc = subprocess.run(["git", *args], capture_output=True, text=True)
    if proc.returncode != 0:
        raise AliasReadError("cannot read git aliases: git %s exited %d: %s" % (" ".join(args), proc.returncode, proc.stderr.strip()))
    return proc.stdout


@functools.cache
def git_builtins() -> frozenset[str]:
    return frozenset(run_git(["--list-cmds=builtins"]).split())


def repo_args(target: str, git_dir: str | None) -> list[str]:
    return ["--git-dir=" + git_dir] if git_dir else ["-C", target]


@functools.cache
def git_aliases(target: str, git_dir: str | None) -> frozenset[str]:
    if not git_dir and not os.path.isdir(target):
        raise MissingDirError(target)
    return frozenset(run_git(repo_args(target, git_dir) + ["--list-cmds=alias"]).split())


def value_options(words: list[str]) -> list[str]:
    """別名值（已切成字）在子命令前面的全域選項。"""
    sub, rest = git_subcommand_args(["git"] + words)
    return words[:len(words) - len(rest) - (1 if sub else 0)]


def moves_target(options: list[str]) -> bool:
    return any(o in MOVING_OPTIONS or o.startswith(("--git-dir=", "--work-tree=")) for o in options)


def injects(options: list[str]) -> bool:
    return any(o == "--config-env" or o.startswith("--config-env=") for o in options) \
        or any(a == "-c" and INJECT_KEY.match(b) for a, b in zip(options, options[1:]))


def config_aliases(skeleton: str) -> dict[str, str | None]:
    """指令裡 git config（含 git config set）設的別名：小寫的名字對到值，值裡有讀不出的字（變數、骨架收掉的引號字串）時是 None。
    設定在 hook 執行時還沒寫進去，git config 讀不到。不追它寫在哪一段、寫進哪個設定檔：出現就當成每個 git 段都看得到。"""
    found: dict[str, str | None] = {}
    for seg in split_text(skeleton, WRITE_SUBST):
        tokens = git_words(stripped_tokens(seg), False)
        for i in (i for i, t in enumerate(tokens) if t.rsplit("/", 1)[-1] == "git"):
            sub, rest = git_subcommand_args(tokens[i:])
            if sub != "config":
                continue
            args = [w for w in rest if not w.startswith("-")]
            key = next((k for k, w in enumerate(args) if re.match(r"(?i)alias\.", w)), None)
            # 鍵後面沒有值是讀（git config alias.x），不是設定
            if key is not None and key + 1 < len(args):
                value = args[key + 1:]
                found[args[key][len("alias."):].lower()] = None if any(UNREADABLE_WORD.search(w) for w in value) else shlex.join(value)
    return found


def alias_subcommands(target: str, git_dir: str | None, word: str, session: str,
                      seen_aliases: frozenset[str], pending: dict[str, str | None]) -> tuple[tuple[str, ...], str, bool, list[str] | None]:
    """word 是目標 repo 的別名時順著別名鏈讀下去，回 (子命令們, 展開後的指令, 換不換目標, 子命令後的參數)：最後是 push、commit
    或 add 回那一個（subtree、send-pack、http-push 回 other）、「git <子命令> <鏈上各層的參數>」（參數照 shell 引號接回，署名比對才看得到值裡的引號）與那些參數；
    ! 開頭的 shell 別名兩個都回，展開是 ! 加上 shell 指令與參數，參數讀不出是 None；其他回 ((), "", False, [])。
    shell 別名的值裡的 git 段再走一遍 git_dirs，它們的展開用 ; 接在後面；值裡的 git 換了目標 repo 也算換目標。
    值在子命令前帶 -C、--git-dir、--work-tree 算換目標；帶別名或 include 的設定注入時兩個都回，展開是整個值，交給 hook 的注入比對。
    git 比對別名名不分大小寫，內建命令分。別名蓋不掉內建命令，鏈走到內建命令就停；繞回讀過的名字（含外層 shell 別名讀過的）就停。
    pending 是同一條指令 git config 設的別名（config_aliases）。值讀不出，或設定檔裡已有同名別名而值不同時（看不出 git 跑的時候
    讀到哪一個），兩個都回、目標當算不出。"""
    names, builtins, seen, args, moved = git_aliases(target, git_dir), git_builtins(), set(seen_aliases), [], False
    while (word.lower() in names or word.lower() in pending) and word not in builtins and word.lower() not in seen:
        name = word.lower()
        seen.add(name)
        configured = run_git(repo_args(target, git_dir) + ["config", "--get", "alias." + name]).strip() if name in names else None
        value = pending.get(name, configured)
        if value is None or configured not in (None, value):
            return GIT_TARGETED, "", True, None
        if value.startswith("!"):
            rows = git_dirs(value[1:], target, session, True, frozenset(), frozenset(seen), pending)
            texts = [" ".join([value] + args)] + [row[2] for row in rows if row[2]]
            moved = moved or any(row[3] != target or row[4] != git_dir for row in rows)
            return GIT_TARGETED, " ; ".join(texts), moved, None
        try:
            words = shlex.split(value)
        except ValueError as e:
            raise AliasReadError("cannot read git alias %s: %s" % (name, e)) from e
        options = value_options(words)
        if injects(options):
            return GIT_TARGETED, " ".join(["git"] + words + args), moved, None
        moved = moved or moves_target(options)
        word, rest = git_subcommand_args(["git"] + words)
        args = rest + args
    if word in GIT_TARGETED:
        return (word,), shlex.join(["git", word] + args), moved, args
    if word in OTHER_PUSHERS:
        return (OTHER_PUSH,), shlex.join(["git", word] + args), moved, args
    if word == "add":
        return ("add",), shlex.join(["git", word] + args), moved, args
    return (), "", False, []


def short_takes_work_tree(token: str) -> tuple[bool, bool]:
    """git commit 的短選項組合（-vam）：回 (會不會從 work tree 收改動, 下一個 token 是不是它的值)。"""
    for k, ch in enumerate(token[1:], 1):
        if ch in COMMIT_SHORT_VALUED:
            return False, k == len(token) - 1
        if ch in COMMIT_SHORT_OPTIONAL:
            return False, False
        if ch not in COMMIT_SHORT_FLAGS:
            return True, False
    return False, False


def commit_takes_work_tree(tokens: list[str]) -> bool:
    """git commit 之後的參數會不會讓 git 在 commit 當下從 work tree 收改動：會收的選項、路徑（含 -- 之後的）、
    讀不確定的參數（不認得的選項、骨架換成 "" 的路徑）都算會。重導向不是參數。
    逐個 token 讀，吃值選項的值原樣跳過：骨架去掉引號後 -m '<' 的值是 <，不能當成重導向而吃掉後面的路徑。"""
    i = 0
    while i < len(tokens):
        token = tokens[i]
        op = REDIRECT_OP.match(token)
        if op:
            i += 2 if op.end() == len(token) else 1
            continue
        if token == "--":
            return i + 1 < len(tokens)
        if token.startswith("--"):
            name = token.split("=", 1)[0]
            if name in COMMIT_VALUED:
                i += 1 if "=" in token else 2
                continue
            if name not in COMMIT_FLAGS:
                return True
        elif token.startswith("-") and len(token) > 1:
            takes, valued = short_takes_work_tree(token)
            if takes:
                return True
            if valued:
                i += 1
        else:
            return True
        i += 1
    return False


def git_target(base: str | None, tokens: list[str], session: str, seen_aliases: frozenset[str],
               pending: dict[str, str | None]) -> list[tuple[str, str, str, str | None, str | None, bool, str | None]]:
    """段裡第一個子命令是 push、commit 或指向它們（或 subtree 這類推送命令、add）的別名的 git 字，回它的每個 (子命令, 指令裡的子命令字, 別名展開後的指令,
    疊上 -C 之後的目錄, --git-dir 的路徑, 會不會從 work tree 收改動, --work-tree 的路徑)；不是別名時展開是空字串；沒有就回空。
    每個 git 字都試：exec -a git git push 的第一個 git 是參數，不是命令。git 不是命令字時（timeout 5 git、env -C d git、
    exec -a git git），看不出 git 在哪個目錄跑，起點算不準：子命令字是別名（目標 repo 的，算不出就用 session 的 repo）才回，
    目錄當算不出；grep git README.md 的 README.md 不是別名，不回。
    git 是命令字、子命令不是內建、目錄卻算不出時讀不到別名，當成 push 也當成 commit，hook 會擋下算不出目標的段。
    別名值換了目標 repo 時，目錄也當算不出。commit 的參數讀不出（shell 別名、讀不到別名）時當成會從 work tree 收改動。
    相對的 --git-dir、--work-tree 跟 git 一樣從所有 -C 疊完的目錄算，不管寫在 -C 前後；有 --git-dir 卻算不出時，目錄也當算不出；
    目錄算不出而 --git-dir 是絕對路徑時，push 與不收 work tree 的 commit 以 git dir 本身當目錄；
    --work-tree 算不出時回 UNREADABLE_WORK_TREE，沒有 --work-tree 時是 None。"""
    for start in (i for i, t in enumerate(tokens) if t.rsplit("/", 1)[-1] == "git"):
        i, target, git_dir, work_tree = start + 1, base if start == 0 else None, None, None
        while i < len(tokens) and tokens[i].startswith("-"):
            if tokens[i] == "-C":
                target = resolve_dir(target, tokens[i + 1], True) if i + 1 < len(tokens) else None
            elif tokens[i] == "--git-dir":
                git_dir = tokens[i + 1] if i + 1 < len(tokens) else ""
            elif tokens[i].startswith("--git-dir="):
                git_dir = tokens[i][len("--git-dir="):]
            elif tokens[i] == "--work-tree":
                work_tree = tokens[i + 1] if i + 1 < len(tokens) else ""
            elif tokens[i].startswith("--work-tree="):
                work_tree = tokens[i][len("--work-tree="):]
            i += 2 if tokens[i] in GIT_VALUED else 1
        if i >= len(tokens):
            continue
        word = tokens[i]
        if word not in GIT_TARGETED and (not ALIAS_NAME.fullmatch(word) or word in git_builtins()):
            continue
        if work_tree is not None:
            work_tree = (resolve_dir(target, work_tree, True) if work_tree else None) or UNREADABLE_WORK_TREE
        resolved = None
        if git_dir is not None:
            resolved = resolve_dir(target, git_dir, True) if git_dir else None
            target = target if resolved else None
        args: list[str] | None = tokens[i + 1:]
        if word in GIT_TARGETED:
            subs, expansion = (word,), ""
        elif start > 0:
            subs, expansion, _, args = alias_subcommands(target or base or session, resolved, word, session, seen_aliases, pending)
            target = None
        elif target is None:
            subs, expansion, args = GIT_TARGETED, "", None
        else:
            subs, expansion, moved, args = alias_subcommands(target, resolved, word, session, seen_aliases, pending)
            target = None if moved else target
        if subs:
            # 一般別名的參數是值裡的再接上指令列上別名後面的
            scan = args is None or commit_takes_work_tree(args if word in GIT_TARGETED else args + tokens[i + 1:])
            # 絕對路徑的 --git-dir 不靠目錄就讀得到 HEAD 與 index；會收 work tree 的 commit 還要目錄當 work tree
            if target is None and word in GIT_TARGETED and resolved and os.path.isabs(git_dir) and not (word == "commit" and scan):
                target = resolved
            return [(sub, word, expansion, target, resolved, sub == "commit" and scan, work_tree) for sub in subs]
    return []


def prefix_git_env(segment: str) -> set[str]:
    """命令位置（段首、env、command 等前綴之後、if 等關鍵字之後）以 NAME= 或 NAME+= 賦值的 git 環境變數，整段只有賦值也算。"""
    names, tokens = set(), segment.split()
    while tokens and (ASSIGNMENT.match(tokens[0]) or tokens[0] in COMMAND_PREFIXES or tokens[0] in SHELL_KEYWORDS):
        if ASSIGNMENT.match(tokens[0]):
            names.add(tokens[0].split("=", 1)[0].rstrip("+"))
        tokens = tokens[1:]
    return names & GIT_ENV


def is_allexport_name(token: str) -> bool:
    """zsh 的選項名不分大小寫、可帶底線：allexport、ALL_EXPORT、all_export 是同一個；noallexport 是關掉，不等於。"""
    return token.lower().replace("_", "") == "allexport"


def option_turns_on_allexport(name: str, on: bool) -> bool:
    """on 是這個開關要開選項（setopt、set -o）還是關（unsetopt、set +o）；選項名帶 no 前綴時方向再反一次。"""
    flat = name.lower().replace("_", "")
    if flat.startswith("no"):
        on, flat = not on, flat[2:]
    return on and flat == "allexport"


def set_turns_on_allexport(args: list[str]) -> bool:
    """set 的短旗標組照字元走：-a 開 allexport，o 吃下一個字當選項名（-o 開、+o 關）。"""
    names = iter(args)
    for arg in names:
        if len(arg) > 1 and arg[0] in "-+" and arg[1:].isalpha():
            on = arg[0] == "-"
            for flag in arg[1:]:
                if flag == "a" and on:
                    return True
                if flag == "o" and option_turns_on_allexport(next(names, ""), on):
                    return True
    return False


def segment_git_env(segment: str) -> set[str]:
    """這段讓 git 環境變數可能生效的寫法：命令位置的賦值、export／declare／typeset／readonly／local 的參數（不管有沒有 -x；
    讀不出名字的參數記成 UNREADABLE_EXPORT）、set -o／shopt -s／setopt／unsetopt 開 allexport 與 set -a（記成 ALLEXPORT）、
    命令字是 source、.、eval、trap（記成 RUNS_TEXT_ENV）、命令字讀不出而參數是 git 環境變數名。"""
    names, tokens = prefix_git_env(segment), stripped_tokens(segment)
    if tokens and tokens[0] in EXPORTERS:
        for t in tokens[1:]:
            if t.startswith("-"):
                continue
            m = EXPORT_ARG.fullmatch(t)
            if not m:
                names.add(UNREADABLE_EXPORT)
            elif m.group(1) in GIT_ENV:
                names.add(m.group(1))
    elif tokens and tokens[0] == "set":
        if set_turns_on_allexport(tokens[1:]):
            names.add(ALLEXPORT)
    elif tokens and tokens[0] == "shopt":
        args = tokens[1:]
        if any(t.startswith("-") and "s" in t for t in args) and any(is_allexport_name(t) for t in args):
            names.add(ALLEXPORT)
    elif tokens and tokens[0] in ("setopt", "unsetopt"):
        # 帶旗標（-a、-m '<pattern>'）時選項名讀不全，當成可能開 allexport
        args = tokens[1:]
        if any(t.startswith("-") for t in args) or any(option_turns_on_allexport(t, tokens[0] == "setopt") for t in args):
            names.add(ALLEXPORT)
    elif tokens and (tokens[0] in RUNS_TEXT or tokens[0] == "trap"):
        names.add(RUNS_TEXT_ENV)
    elif tokens and UNREADABLE_WORD.search(tokens[0]):
        # 命令字讀不出，可能是 export：參數是 git 環境變數名或它的賦值就當成生效
        names.update(m.group(1) for m in map(EXPORT_ARG.fullmatch, tokens[1:]) if m and m.group(1) in GIT_ENV)
    return names


def git_env(skeleton: str) -> set[str]:
    """整條指令（含命令替換與 bash -c 的本體）裡的 segment_git_env，加上命令字不是 echo、printf（沒帶 -v）的段裡以字邊界出現的 git 環境變數名
    （路徑與名字拼接的寫法逐一補不完，看名字當底）。不追賦值作用在哪一段：出現就當成每個 push／commit 段都生效。"""
    names = set()
    for seg in split_text(skeleton, WRITE_SUBST):
        names |= segment_git_env(seg)
        tokens = stripped_tokens(seg)
        if tokens and tokens[0] == "printf":
            # printf -v NAME、-vNAME 把值寫進變數；選項字可以帶跳脫（\-v）
            flags = [ESCAPE.sub(r"\1", t) for t in tokens[1:]]
            if any(t.startswith("-v") for t in flags):
                names |= set(GIT_ENV_NAME.findall(" ".join(t.removeprefix("-v") for t in flags)))
        elif not tokens or tokens[0] != "echo":
            names |= set(GIT_ENV_NAME.findall(seg))
    return names


def split_gaps(text: str) -> tuple[list[str], list[list[str]]]:
    """跟 split_text 一樣拆段（不拆命令替換，呼叫者先 lift），回 (段, 每段之前夾的全部運算子)；運算子清單比段多一份，最後一份是結尾的。"""
    protected = REDIRECT_GLUED.sub(lambda m: m.group(0).translate(PLACEHOLDERS), text)
    parts = re.split("(%s)" % SPLIT.pattern, protected)
    segments, gaps, gap = [], [], []
    for k, part in enumerate(parts):
        if k % 2:
            gap.append(part)
            continue
        seg = part.translate(RESTORE).strip()
        if not seg:
            continue
        gaps.append(gap)
        segments.append(seg)
        gap = []
    gaps.append(gap)
    return segments, gaps


def split_with_ops(text: str) -> list[tuple[str, str, str]]:
    """每段帶著前後的運算子 (前, 段, 後)，開頭與結尾是空字串。
    兩段之間夾了幾個運算子（&& 後面換行）時取不是換行的那個，換行只是排版。"""
    segments, gaps = split_gaps(text)
    ops = [next((op for op in gap if op != "\n"), gap[0] if gap else "") for gap in gaps[:-1]] + [""]
    return [(ops[k], seg, ops[k + 1]) for k, seg in enumerate(segments)]


def stripped_tokens(segment: str) -> list[str]:
    tokens = command_tokens(segment)
    while tokens and tokens[0] in SHELL_KEYWORDS:
        tokens = command_tokens(" ".join(tokens[1:]))
    return tokens


def changes_dir(seg: str) -> bool:
    """這段可能換目錄：任何位置有整個字就是 cd、chdir、pushd、popd 的 token（docs/cd 這種路徑不算），或命令字是 eval、source、.，
    或命令字讀不出來（$x、引號、跳脫）。"""
    tokens = stripped_tokens(seg)
    word = tokens[0] if tokens else ""
    return any(t in DIR_WORDS for t in seg.split()) or word in RUNS_TEXT or bool(UNREADABLE_WORD.search(word))


def tracked_cd(seg: str) -> bool:
    return seg.split()[0] in TRACKED_CD


def cd_trackable(outer: str, parts: list[tuple[str, str, str]]) -> bool:
    """整條指令只用 &&、;、換行串起來，沒有括號、複合指令、餵給直譯器的 heredoc，每個換目錄的段都是段首字面的 cd、pushd：
    這時每個 cd 執不執行都看得出來。"""
    if "(" in outer or ")" in outer:
        return False
    for before, seg, _ in parts:
        executor_heredoc = "<<" in seg and bool(EXECUTOR.search(seg))
        if before not in TRACKED_OPS or seg.split()[0] in COMPOUND_WORDS or executor_heredoc or (changes_dir(seg) and not tracked_cd(seg)):
            return False
    return True


def is_index_writer(seg: str) -> bool:
    """段裡任何一個 git 字（timeout 9 git add -A 的 git 不在命令字位置）的子命令會寫 index。"""
    tokens = stripped_tokens(seg)
    return any(t.rsplit("/", 1)[-1] == "git" and git_subcommand_args(tokens[i:])[0] in INDEX_WRITERS for i, t in enumerate(tokens))


def pipes_into_index_writer(parts: list[tuple[str, str, str]], k: int, inner: list[str]) -> bool:
    """第 k 段之後同一條管線（|，到 &&、||、;、換行為止）有段是會寫 index 的 git 子命令，或管線以 & 結尾放背景：管線兩邊同時跑，
    背景的管線跟後面的段也同時跑。|& 切段時取到的運算子是 |，同樣算管線。
    後面的段帶命令替換（cat <(git add -A)）時，本體也算那一段的內容；本體分不準是哪一段的，看整條指令的本體，只會多擋。"""
    j = k
    while parts[j][2] == "|":
        j += 1
        seg = parts[j][1]
        if is_index_writer(seg) or (WRITE_SUBST in seg and any(is_index_writer(s) for body in inner for s in split_text(body, WRITE_SUBST))):
            return True
    return parts[j][2] == "&"


def writes_nothing(seg: str) -> bool:
    """這段沒有命令替換，每個寫出去的重導向都寫到 SINK_TARGETS，或是 >& 接 fd。"""
    return WRITE_SUBST not in seg and all(target in SINK_TARGETS or (op.endswith(">&") and FD_TARGET.fullmatch(target))
                                          for op, target in OUTPUT_REDIRECT.findall(seg))


def reads_only(seg: str) -> bool:
    """略過 if、{ 這類關鍵字後，第一個字就是 READ_ONLY_PIPE 裡的名字：前面有賦值、env 或寫成路徑都不算，
    賦值可以讓指令照環境變數跑別的東西，路徑可能是 repo 裡同名的腳本。"""
    words = seg.split()
    while words and words[0] in SHELL_KEYWORDS:
        words = words[1:]
    return bool(words) and words[0] in READ_ONLY_PIPE and writes_nothing(seg)


def pipes_into_writer(parts: list[tuple[str, str, str]], gaps: list[list[str]], k: int) -> bool:
    """第 k 段所在的管線元素接著 | 時，管線後面有段不是只讀：commit 從 work tree 收改動時，管線兩邊同時跑，那段可能在憑證掃描之後才改檔。
    commit 在 ( )、{ } 或 if、while 這類複合指令裡時，整個群組是管線的一個元素，群組裡 commit 之後的 ;、&& 不讓管線結束。
    commit 自己這層的管線結束後還要往外看：包住它的群組也可能接著管線。
    level 是相對第 k 段的層數，floor 是目前包住 commit 的最外層；done 表示 commit 在 floor 這層已經結束，這層後面的 | 跟它無關；
    piped 是正在檢查的那條管線所在的層。"""
    level = floor = 0
    piped, done = None, False

    def close() -> None:
        nonlocal floor, done, piped
        if piped is not None and level < piped:
            piped = None
        if level < floor:
            floor, done = level, False

    for i in range(k + 1, len(parts) + 1):
        prev = ""
        layout_newline = any(op != "\n" for op in gaps[i])
        for op in gaps[i]:
            if (op == "&" and prev == "|") or (op == "\n" and layout_newline):
                pass  # |& 也是管線；跟別的運算子夾在一起的換行只是排版
            elif op == "(":
                level += 1
            elif op == ")":
                level -= 1
                close()
            elif op == "|":
                if piped is None and not done and level == floor:
                    piped = level
            else:
                if piped is not None and level <= piped:
                    piped = None
                done = done or level == floor
            prev = op
        if i == len(parts):
            break
        seg = parts[i][1]
        word = seg.split()[0]
        if word in GROUP_CLOSERS:
            level -= 1
            if piped is not None and level >= piped and not writes_nothing(seg):
                return True
            close()
            continue
        if word in GROUP_OPENERS:
            level += 1
        if piped is not None and not reads_only(seg):
            return True
    return False


def walk_git_dirs(parts: list[tuple[str, str, str]], gaps: list[list[str]], prints_only: list[bool], inner: list[str], here: str | None,
                  track: bool, env: set[str], session: str, seen_aliases: frozenset[str],
                  pending: dict[str, str | None]) -> list[tuple[str, str, str, str | None, str | None, set[str], bool, str | None, bool, str]]:
    """依序走過各段，回每個 push／commit 段的 (子命令, 子命令字, 別名展開, 目錄, --git-dir, 生效的 git 環境變數,
    會不會從 work tree 收改動, --work-tree, 前面有沒有 cd、chdir、pushd 以外的段, 段)。track 時照段首的 cd、pushd 疊目錄：
    && 之後的 cd 可能沒執行，只有一種 shell 認得的 cd（chdir、cd -q 等）可能執行了卻失敗，所以從第一個這樣的 cd 起，
    shell 可能停在之後走過的任何一個目錄。&& 鏈裡照最後一個 cd 算；鏈在 ; 或換行斷掉之後，走過的目錄不只一個就算不準。
    env 是整條指令的 git_env，不空時每一段的目錄都算不出。prints_only 跟 parts 同順序，是這段自己帶的命令替換本體
    都 message_only：本體在 commit 之前跑，不是的話那個 commit 也當成前面有別的段。commit 在 while、until 的條件裡
    會在迴圈本體之後再跑，後面接 & 時跟後面的段同時跑，兩種也都當成前面有別的段。從 work tree 收改動的 commit 後面接管線、
管線裡有段不是只讀時也一樣，commit 在群組裡時看包住它的群組接的管線。gaps 是每段之前夾的全部運算子，跟 parts 對齊。"""
    found, visited, other = [], None, False
    for k, ((before, seg, after), own_ok) in enumerate(zip(parts, prints_only)):
        if visited is not None and before in STATEMENT_BREAKS:
            here, visited = (here if len(visited) == 1 else None), None
        tokens = stripped_tokens(seg)
        if track and tracked_cd(seg):
            if visited is None and (before == "&&" or one_shell_cd(tokens)):
                visited = {here}
            here = cd_target(here, tokens[1:])
            if visited is not None:
                visited.add(here)
            continue
        # git 2>/dev/null push：重導向夾在 git 與子命令之間
        for sub, word, expansion, target, git_dir, scan, work_tree in git_target(here, git_words(tokens, False, False), session, seen_aliases, pending):
            after_other = other or (sub == "commit" and (not own_ok or after == "&" or seg.split()[0] in ("while", "until")
                                                         or (after == "|" and pipes_into_index_writer(parts, k, inner))
                                                         or (scan and pipes_into_writer(parts, gaps, k))))
            found.append((sub, word, expansion, None if env else target, git_dir, env, scan, work_tree, after_other, seg))
        other = other or not tracked_cd(seg)
    return found


def message_only(body: str) -> bool:
    """命令替換本體只印字：每段的第一個字在 MESSAGE_COMMANDS 裡，沒有寫檔目標，也沒有再巢狀的命令替換。"""
    if lift_substitutions(body, WRITE_SUBST)[1]:
        return False
    for seg in split_text(body, WRITE_SUBST):
        words = seg.split()
        if not words or words[0] not in MESSAGE_COMMANDS or segment_command(seg)[1]:
            return False
    return True


def segments_print_only(skeleton: str, parts: list[tuple[str, str, str]], inner: list[str]) -> list[bool]:
    """跟 parts 同順序，每段自己帶的命令替換本體是不是都 message_only。本體照出現順序分給帶著 $S 的段；
    有算術展開（一個 $S 對到零或多個本體）或 $S 數目跟本體數目對不上（指令裡本來就寫了 $S）時分不準，
    帶 $S 的段都改看整條指令的本體，只會多擋。"""
    counts = [seg.count(WRITE_SUBST) for _, seg, _ in parts]
    if "$((" in skeleton or sum(counts) != len(inner):
        whole = all(message_only(body) for body in inner)
        return [whole or not n for n in counts]
    result, k = [], 0
    for n in counts:
        result.append(all(message_only(body) for body in inner[k:k + n]))
        k += n
    return result


def git_dirs(skeleton: str, cwd: str | None, session: str, subshell: bool = False, env: frozenset[str] = frozenset(),
             seen_aliases: frozenset[str] = frozenset(), pending: dict[str, str | None] | None = None
             ) -> list[tuple[str, str, str, str | None, str | None, set[str], bool, str | None, bool, str]]:
    """外層有換目錄的寫法而追不了（或本身就在子 shell 裡）時，每段從算不準起算，只有 -C 的絕對路徑讀得出。
    命令替換的本體另走一遍，當子 shell：外層換過目錄，看不出本體在哪個 cd 之後執行，從算不準起算；
    也看不出本體什麼時候跑，所以本體裡的段都當成前面有別的段。commit 段自己帶的命令替換照 segments_print_only 判斷。
    session 是 hook 的 cwd，git 不是命令字而目錄算不出時從這裡讀別名；seen_aliases 是外層 shell 別名已經讀過的別名名；
    pending 是外層指令 git config 設的別名，跟這段文字自己設的合在一起用。"""
    outer, inner = lift_substitutions(skeleton, WRITE_SUBST)
    parts = split_with_ops(outer)
    moved = any(changes_dir(seg) for _, seg, _ in parts)
    track = not moved or (not subshell and cd_trackable(outer, parts))
    env = set(env) | git_env(skeleton)
    pending = (pending or {}) | config_aliases(skeleton)
    prints_only = segments_print_only(skeleton, parts, inner)
    found = walk_git_dirs(parts, split_gaps(outer)[1], prints_only, inner, cwd if track else None, track, env, session, seen_aliases, pending)
    for body in inner:
        found += [row[:8] + (True,) + row[9:] for row in git_dirs(body, None if moved else cwd, session, True, frozenset(env), seen_aliases, pending)]
    return found


SKELETON_SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, os.pardir, "hooks", "cmd-skeleton.pl")
SHELLS = frozenset(("bash", "sh", "zsh", "dash", "ksh"))
# 命令字前的包裝指令與它們吃值的選項：選項整個略過，後面才是命令字
PREFIX_OPTIONS = {
    "sudo": frozenset(("-u", "-g", "-h", "-p", "-C", "-D", "-R", "-T", "-U", "-r", "-t", "--user", "--group", "--host", "--prompt",
                       "--close-from", "--chdir", "--chroot", "--command-timeout", "--other-user", "--role", "--type")),
    "env": frozenset(("-u", "-C", "-P", "-S", "--unset", "--chdir", "--split-string")),
    "nice": frozenset(("-n", "--adjustment")),
    "exec": frozenset(("-a",)),
    **{word: frozenset() for word in ("command", "time", "nohup", "noglob", "nocorrect", "-")},
}
# 子命令那個字讀不出：變數、命令替換、程序替換、骨架收掉的引號字串、萬用字元
UNREADABLE_SUBCOMMAND = re.compile(r"[$`\"'*?\[(]")
# python／node／perl／ruby 的 -c、-e、-p、-E、--eval、--print 後面那個字面字串（單引號、雙引號或 $'…'）。
# 前面可以有至多 8 個選項，每個選項可帶一個值（-W ignore、--input-type=module）。
# 開頭前面不能是路徑字元、選項數有上限，所以一長串 a/a/a/… 或 python -x python -x … 每個起點只往後試幾個字，不會重掃到尾
INTERPRETER_NAME = r"""(?:[\w./-]*/)?(python[0-9.]*|node|nodejs|perl|ruby)(?![\w./-])"""
INTERPRETER = r"""(?<![\w./-])""" + INTERPRETER_NAME
INTERPRETER_WORD = re.compile(INTERPRETER_NAME)
INTERPRETER_STRING = re.compile(INTERPRETER + r"""(?:\s+-[\w-]+(?:=[^\s'"]*)?(?:\s+(?![-'"$])[^\s;&|()<>'"]+)?){0,8}?"""
                                r"""\s+(?:-[A-Za-z]*[ceEp]|--eval|--print)\s*"""
                                r"""(?:'([^']*)'|"((?:[^"\\]|\\.)*)"|\$'((?:[^'\\]|\\.)*)')""")
# heredoc 運算子（<<EOF、<<-'EOF'、<<\EOF、<<"EOF"，不是 <<<）
HEREDOC_OP = re.compile(r"""(?<!<)<<(?!<)(-?)[ \t]*\\?(['"]?)([\w.@%+-]+)\2""")
# 簡單指令的分界：換行（續行已先換成空白）、運算子、括號、反引號
COMMAND_BREAK = re.compile(r"[;&|()`\n]")
REDIRECT_WORD = re.compile(r"^\d*(?:[<>]&?|&>)")
# python 的整行註解：只是提到 git push 的註解不算呼叫。本體有三引號或行尾續行時，# 開頭的行可能在字串裡，不拿掉
COMMENT_LINE = re.compile(r"^[ \t]*#.*$", re.M)
PY_MULTILINE_STRING = re.compile(r"\"\"\"|'''|\\\n")
GIT_IN_STRING = re.compile(r"\bgit\b")
GIT_WRITE_IN_STRING = re.compile(r"\b(?:push|commit|add)\b")
STDIN_FILES = ("-", "/dev/stdin", "/dev/fd/0", "/proc/self/fd/0")
# 簡單指令的 stdin 從哪來（simple_commands 的第二欄）。後三種的文字 hook 讀不到
STDIN_NONE, STDIN_FILE, STDIN_HEREDOC, STDIN_PIPE, STDIN_HERE_STRING, STDIN_PROCSUB = "", "file", "heredoc", "pipe", "here-string", "procsub"
STDIN_UNREADABLE = frozenset((STDIN_PIPE, STDIN_HERE_STRING, STDIN_PROCSUB))
# fd 0 的輸入重導向：<、0<、<<<、<<、<<-；<&、<> 不算，stdin 來源照前面的
STDIN_REDIRECT = re.compile(r"(0?)(<<<|<<-?|<(?![&>]))")
# < 的目標讀不出是哪個檔：引號、變數、反引號、萬用字元，或 /dev/、/proc/ 底下（/dev/./stdin、/proc/$$/fd/0 都是 stdin）
STDIN_UNREADABLE_TARGET = re.compile(r"[\"'$`*?\[]|^/(?:dev|proc)/")
# 會把讀進來的文字當指令跑的命令
SOURCES = frozenset(("source", "."))
# 只改執行方式、後面接著要跑的指令的包裝指令；它們的選項與數字、時間、訊號這類值略過，下一個字才是被跑的指令
RUN_WRAPPERS = frozenset(("timeout", "stdbuf", "doas", "setsid", "ionice", "chrt", "taskset", "unbuffer", "caffeinate",
                          "sudo", "env", "nice", "nohup", "command", "time", "exec"))
WRAPPER_VALUE = re.compile(r"[\d.]+[smhdkKMG%]?|0x[0-9A-Fa-f]+|[A-Z]+")
# lift_substitutions 換掉的本體在字裡的記號，後面接本體的編號
LIFTED = "\x02"
LIFTED_NUMBERED = re.compile("\x02(\\d+)\x03")


class SkeletonError(Exception):
    """cmd-skeleton.pl 失敗。"""


def skip_options(words: list[str], valued: frozenset[str]) -> list[str]:
    """略過開頭的選項，吃值的選項連值一起；短選項群組裡吃值的那個字在群組最後時，下一個字是它的值。"""
    i = 0
    while i < len(words) and words[i].startswith("-") and words[i] != "-":
        word = words[i]
        i += 1
        if word == "--":
            break
        if word.startswith("--"):
            i += "=" not in word and word in valued
            continue
        k = next((k for k, ch in enumerate(word[1:], 1) if "-" + ch in valued), None)
        i += k == len(word) - 1
    return words[i:]


def command_words(words: list[str]) -> list[str]:
    """去掉命令字前的關鍵字（{、if、then、!…）、NAME=值與包裝指令（連同它們的選項）。"""
    while words:
        if words[0] in SHELL_KEYWORDS or ASSIGNMENT.match(words[0]):
            words = words[1:]
        elif words[0] in PREFIX_OPTIONS:
            words = skip_options(words[1:], PREFIX_OPTIONS[words[0]])
        else:
            break
    return words


class BraceLimitError(Exception):
    """一個字的大括號展開超過 BRACE_LIMIT 個字：讀不完，呼叫者當讀不出擋下。"""


# 一個字最多展開成幾個字，跟單一範圍的上限 1000 一樣。幾組大括號相乘會暴增（25 組 {a,b} 是 3 千多萬個），算到 hook 逾時就等於放行
BRACE_LIMIT = 1000
# 要展開大括號的字最長幾個字元：每個 { 都往後找配對，巢狀的 {a{a{a…}}} 是二次方
BRACE_WORD_LIMIT = 1024
EXPANDABLE_BRACE = re.compile(r"(?<![$\\]){")


def expand_braces(word: str) -> list[str]:
    """照 bash 展開沒加引號的 {a,b} 與 {1..3}、{a..c}；${…}、跳脫的 \\{、沒有逗號也不是範圍的 {x} 不展開。
    展開超過 BRACE_LIMIT 個字，或要展開的字長過 BRACE_WORD_LIMIT 時丟 BraceLimitError。"""
    if len(word) > BRACE_WORD_LIMIT and EXPANDABLE_BRACE.search(word):
        raise BraceLimitError("a word of more than %d characters has {…} to expand" % BRACE_WORD_LIMIT)
    out: list[str] = []
    _expand_braces(word, out)
    return out


def _expand_braces(word: str, out: list[str]) -> None:
    at = 0
    while (start := word.find("{", at)) >= 0:
        at = start + 1
        if word[start - 1:start] in ("$", "\\"):
            continue
        depth, parts, last = 0, [], start + 1
        for end in range(start, len(word)):
            ch = word[end]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            elif ch == "," and depth == 1:
                parts.append(word[last:end])
                last = end + 1
        else:
            break
        if parts:
            choices = parts + [word[last:end]]
        else:
            m = re.fullmatch(r"(-?\d+)\.\.(-?\d+)|([A-Za-z])\.\.([A-Za-z])", word[start + 1:end])
            if not m:
                continue
            lo, hi = (int(m.group(1)), int(m.group(2))) if m.group(1) else (ord(m.group(3)), ord(m.group(4)))
            if abs(hi - lo) > 1000:
                continue    # shortcut: 超過 1000 個的範圍不展開，沒有指令會這樣寫檔名，真的遇到再改成照需要展開
            step = 1 if hi >= lo else -1
            choices = [str(n) if m.group(1) else chr(n) for n in range(lo, hi + step, step)]
        for choice in choices:
            _expand_braces(word[:start] + choice + word[end + 1:], out)
        return
    if len(out) >= BRACE_LIMIT:
        raise BraceLimitError("a word expands to more than %d words through {…}" % BRACE_LIMIT)
    out.append(word)


def stdin_source(before: str, tokens: list[str], openers: list[str] | None) -> str:
    """一個簡單指令的 stdin 來源：最後一個 fd 0 的輸入重導向說了算，目標是 <(…) 時是程序替換；沒有重導向時，前面是 | 就是管線。
    tokens 是 lift 過的骨架 token，替換是 LIFTED 記號，openers 是記號編號對到的開頭；openers 是 None（記號跟本體對不上）時
    每個記號都當程序替換，只會多擋。"""
    source = STDIN_PIPE if before == "|" else STDIN_NONE
    for k, token in enumerate(tokens):
        m = STDIN_REDIRECT.match(token)
        if not m:
            continue
        op = m.group(2)
        if op == "<<<":
            source = STDIN_HERE_STRING
        elif op.startswith("<<"):
            source = STDIN_HEREDOC
        else:
            target = token[m.end():] or (tokens[k + 1] if k + 1 < len(tokens) else "")
            sub = LIFTED_NUMBERED.fullmatch(target)
            if sub and (openers is None or openers[int(sub.group(1))] == "<("):
                source = STDIN_PROCSUB
            elif sub or target in STDIN_FILES or STDIN_UNREADABLE_TARGET.search(target):
                continue    # 讀不出是哪個檔（/dev/stdin、"$IN"、$(…)），可能還是原本的 stdin，來源照前面的
            else:
                source = STDIN_FILE
    return source


def simple_commands(skeleton: str) -> list[tuple[list[str], str]]:
    """骨架（cmd-skeleton.pl --subshells）裡每個會執行的簡單指令，回 (字列, stdin 來源，見 stdin_source)。
    字列去掉命令字前的關鍵字與包裝指令、拿掉重導向、展開大括號；$(…)、反引號與 bash -c、eval 的字串各自再讀成簡單指令，
    在外層的字裡照原文寫回 $(…)，程序替換寫回 <(…)、>(…)（本體數目跟記號對不上時寫成 $(…)）。"""
    openers: list[str] = []
    outer, inner = lift_substitutions(skeleton, LIFTED, openers)
    count = iter(range(len(outer)))
    numbered = re.sub(LIFTED, lambda _: "%s%d\x03" % (LIFTED, next(count)), outer)
    exact = outer.count(LIFTED) == len(inner)

    def restore(word: str) -> str:
        return LIFTED_NUMBERED.sub(lambda m: "%s%s)" % (openers[int(m.group(1))], inner[int(m.group(1))]) if exact else "$(…)", word)

    rows = []
    for before, seg, _ in split_with_ops(numbered):
        tokens = seg.split()
        words = command_words(git_words(tokens, strict=False))
        rows.append(([restore(w) for word in words for w in expand_braces(word)], stdin_source(before, tokens, openers if exact else None)))
    for body in inner:
        rows += simple_commands(body)
    return rows


def reads_stdin_commands(words: list[str], stdin: str) -> bool:
    """words[0] 是 shell 或 source、.，它跑的指令文字 hook 讀不到。第一個位置參數是 <(…)（程序替換的輸出）時讀不到。
    shell 沒有 -c 字串時，stdin 是讀不到的來源（STDIN_UNREADABLE）或帶 -s，而且沒有腳本檔名或檔名是 -、/dev/stdin 這類 stdin 的檔名時讀不到。
    source、. 沒有選項：沒有參數或參數是 stdin 的檔名，而 stdin 讀不到時讀不到；stdin 是檔案時跟 bash - < x.sh 一樣放行。"""
    sourcing = words[0] in SOURCES
    options, i = set(), 1
    while not sourcing and i < len(words) and words[i][:1] in ("-", "+") and words[i] not in ("-", "--"):
        word = words[i]
        i += 1
        if word.startswith("--"):
            i += word in ("--rcfile", "--init-file")
            continue
        options.update(word[1:])
        i += word[-1:] in ("o", "O")
    if "c" in options:
        return False
    i += words[i:i + 1] == ["--"]
    if words[i:i + 1] and words[i].startswith("<("):
        return True
    from_stdin = i >= len(words) or words[i] in STDIN_FILES
    if sourcing:
        return from_stdin and stdin in STDIN_UNREADABLE
    return (stdin in STDIN_UNREADABLE or "s" in options) and ("s" in options or from_stdin)


ANSI_C = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f", "v": "\v",
          "\\": "\\", "'": "'", '"': '"', "?": "?"}
ANSI_C_ESCAPE = re.compile(r"\\(x[0-9A-Fa-f]{1,2}|u[0-9A-Fa-f]{1,4}|U[0-9A-Fa-f]{1,8}|[0-7]{1,3}|c.|.)", re.S)


def _ansi_c_escape(m: re.Match) -> str:
    e = m.group(1)
    if e[0] in "xuU" and len(e) > 1:
        n = int(e[1:], 16)
        return chr(n) if n < 0x110000 and not 0xD800 <= n < 0xE000 else "?"
    if e[0] in "01234567":
        return chr(int(e, 8) & 0xFF)
    if e[0] == "c" and len(e) > 1:
        return chr(ord(e[1]) & 0x1F)
    return ANSI_C.get(e, "\\" + e)


def ansi_c(body: str) -> str:
    """$'…' 本體照 bash 解開跳脫後的字面，跟 cmd-skeleton.pl 的 ansi_c 同一張表；bash 的字串到 NUL 就結束。
    認不得的跳脫照原樣留著。"""
    return ANSI_C_ESCAPE.sub(_ansi_c_escape, body).split("\0", 1)[0]


def heredoc_command(segment: str) -> str | None:
    """一個簡單指令的文字（heredoc 運算子已拿掉）的命令字是 python／node／perl／ruby 時回它的名字。"""
    kept, target = [], False
    for word in segment.split():
        if target:
            target = False
        elif r := REDIRECT_WORD.match(word):
            target = r.end() == len(word)
        else:
            kept.append(word)
    words = command_words(kept)
    m = INTERPRETER_WORD.fullmatch(words[0]) if words else None
    return m.group(1) if m else None


def interpreter_heredocs(command: str) -> list[tuple[str, str]]:
    """餵給直譯器的 heredoc 本體，回 (直譯器, 本體)。照 bash 的規則：本體從運算子那一行的下一行起（同一行有幾個 heredoc 就依序接著），
    到整行等於分隔字的那一行為止（<<- 只容許開頭 tab）。直譯器要是運算子所在簡單指令的命令字，重導向寫在命令字前面也算。
    一次往前掃：每個本體只找一次結尾，同一段指令只讀一次命令字。"""
    text = command.replace("\\\n", "  ")
    masked = re.sub(r"'[^'\n]*'|\"(?:[^\"\\\n]|\\.)*\"", lambda q: " " * len(q.group()), text)
    breaks = [m.start() for m in re.finditer(r"[;|()`\n]|(?<![<>])&(?!>)", masked)]
    texts: list[tuple[str, str]] = []
    names: dict[tuple[int, int], str | None] = {}
    body_start, resume = 0, 0
    for m in HEREDOC_OP.finditer(text):
        if body_start <= m.start() < resume:
            continue
        line_end = text.find("\n", m.end())
        if line_end < 0:
            break
        start = max(line_end + 1, resume)
        end_line = re.compile((r"^\t*%s$" if m.group(1) else r"^%s$") % re.escape(m.group(3)), re.M).search(text, start)
        body_start, resume = start, end_line.end() + 1 if end_line else len(text)
        k = bisect.bisect_left(breaks, m.start())
        span = (breaks[k - 1] + 1 if k else 0, breaks[k] if k < len(breaks) else len(text))
        if span not in names:
            names[span] = heredoc_command(HEREDOC_OP.sub(" ", text[span[0]:span[1]]))
        if name := names[span]:
            body = command[start:end_line.start() if end_line else len(command)]
            if name.startswith("python") and not PY_MULTILINE_STRING.search(body):
                body = COMMENT_LINE.sub("", body)
            texts.append((name, body))
    return texts


def interpreter_texts(command: str) -> list[tuple[str, str]]:
    """原始指令裡交給 python／node／perl／ruby 的程式文字：-c／-e／-p／-E 的字面字串與 heredoc 本體，回 (直譯器, 文字)。"""
    texts = []
    for m in INTERPRETER_STRING.finditer(command):
        body = next(g for g in m.groups()[1:] if g is not None)
        texts.append((m.group(1), ansi_c(body) if m.group(4) is not None else body))
    return texts + interpreter_heredocs(command)


def run_command_index(words: list[str], wrappers: frozenset[str] = RUN_WRAPPERS) -> int:
    """跳過 wrappers 包裝指令與它們的選項、值後，被跑的那個字的位置。
    兩個字元的短選項（-u root）下一個字當它的值，除非那個字就是 shell。"""
    i = 0
    while i < len(words) and words[i].rsplit("/", 1)[-1] in wrappers:
        i += 1
        while i < len(words) and (words[i].startswith("-") or WRAPPER_VALUE.fullmatch(words[i]) or ASSIGNMENT.match(words[i])):
            short = len(words[i]) == 2 and words[i].startswith("-") and words[i] != "--"
            i += 1
            if short and i < len(words) and words[i].rsplit("/", 1)[-1] not in SHELLS:
                i += 1
    return i


# git(1) 列出的旗標，加上 GIT_VALUED 與沒寫在 OPTIONS 的 --list-cmds=。清單外的長選項吃不吃下一個字不知道，認不出哪個字是子命令
GIT_FLAGS = ("--version", "--help", "--exec-path", "--html-path", "--man-path", "--info-path", "--paginate", "--no-pager",
             "--bare", "--no-replace-objects", "--no-lazy-fetch", "--no-optional-locks", "--no-advice",
             "--literal-pathspecs", "--glob-pathspecs", "--noglob-pathspecs", "--icase-pathspecs")
GIT_SHORT_FLAG = re.compile(r"-[A-Za-z]")
# xargs、watch、parallel 也把後面的字當指令跑。只在這裡算包裝指令：grant gate 的 RUNNERS 對 xargs 要看後面每個字，不能跳過
GIT_RUN_WRAPPERS = RUN_WRAPPERS | {"xargs", "watch", "parallel"}
# find 這幾個動作後面接的是它要跑的指令
FIND_EXEC = frozenset(("-exec", "-execdir", "-ok", "-okdir"))
# 收 --名=值 寫法的吃值選項；-C、-c 只收下一個字當值
GIT_EQ_VALUED = frozenset(GIT_VALUED) - {"-C", "-c"} | {"--list-cmds"}
# 命令字是展開、展開出來的就是 git：${G:-git}、${G:=git}（預設值可帶路徑）、$(echo git)、$(command -v git)、$(which git)。
# $(git var GIT_EDITOR) 這種裡面跑 git 子指令的，展開出來是別的程式，不算；G=git; $G 要追賦值，不認
EXPANDED_GIT = re.compile(r"\$\{[A-Za-z_][A-Za-z0-9_]*:?[-=](?:[^{}\s]*/)?git\}"
                          r"|\$\(\s*(?:echo|command\s+-v|which)\s+(?:[^()\s]*/)?git\s*\)")


def unknown_global_option(options: list[str]) -> str:
    """git 與子命令之間第一個 git 手冊沒列的全域選項，都認得回空字串。吃值的選項連同它的值一起跳過，值裡有空白也一樣。"""
    i = 0
    while i < len(options):
        word = options[i]
        name = word.split("=", 1)[0]
        if word in GIT_VALUED:
            i += 2
            continue
        if not (word in GIT_FLAGS or GIT_SHORT_FLAG.fullmatch(word)
                or ("=" in word and name in GIT_EQ_VALUED)):
            return word
        i += 1
    return ""


def is_exclude_pathspec(word: str) -> bool:
    """git 的排除 pathspec：長寫法 :(…) 裡逗號分開的某一項正好是 exclude（attr:!exclude 是屬性名，不算），
    或短寫法 : 後面的魔術字元（/、!、^）裡有 ! 或 ^。"""
    if word.startswith(":("):
        return ")" in word and "exclude" in (m.strip() for m in word[2:word.index(")")].split(","))
    return bool(re.match(r":[/!^]*[!^]", word))


def emptied_add_excludes(command: str) -> int:
    """原文裡 git add 的排除 pathspec 中，骨架一定收成 ''／"" 的個數：帶空白或運算子的。單引號裡的 $ 與反引號骨架照原樣留著，
    算進來會讓旁邊一個真的讀不全的路徑被當成排除；雙引號裡的 $ 雖然也收成 ""，不算只會多擋。
    原文照 shell 的引號與跳脫切字，骨架的佔位字對不回是哪個值，security-guard 只在佔位字不比這個數多時才全部當排除。
    只數命令字是 git 的指令，註解不數；有 heredoc 時回 0，本體在原文裡看起來像指令、骨架卻拿掉了，數了會讓別的佔位字被當成排除。
    引號讀不出時也回 0：回 0 時佔位字照舊當讀不全的路徑，只會多擋。"""
    if "<<" in command:
        return 0
    lex = shlex.shlex(command, posix=True, punctuation_chars="();<>|&\n")
    lex.whitespace, lex.whitespace_split, lex.commenters = " \t\r", True, "#"
    try:
        tokens = list(lex) + [";"]
    except ValueError:
        return 0
    count, words = 0, []
    for token in tokens:
        if not FILTER_OPERATOR.fullmatch(token):
            words.append(token)
            continue
        at = run_command_index(words, GIT_RUN_WRAPPERS)
        if at < len(words) and words[at].rsplit("/", 1)[-1] == "git":
            sub, rest = git_subcommand_args(words[at:])
            if sub == "add":
                count += sum(1 for w in rest if is_exclude_pathspec(w) and re.search(r"[\s|&;<>()]", w))
        words = []
    return count


def git_calls(command: str) -> list[tuple[str, ...]]:
    """指令裡每個 git 字與要擋的寫法，見模組說明的 gitcalls。"""
    # --shell-only: a comment, a python heredoc body or [[ ]] is not a command the shell runs
    proc = subprocess.run(["perl", SKELETON_SCRIPT, "--subshells", "--shell-only"], input=command, capture_output=True, text=True)
    if proc.returncode != 0:
        raise SkeletonError("cmd-skeleton.pl exited %d: %s" % (proc.returncode, proc.stderr.strip()))
    rows: list[tuple[str, ...]] = []
    for name, body in interpreter_texts(command):
        if GIT_IN_STRING.search(body) and GIT_WRITE_IN_STRING.search(body):
            rows.append(("interpreter", name))
    for words, stdin in simple_commands(proc.stdout):
        run = words[run_command_index(words):]
        if run and run[0].rsplit("/", 1)[-1] in SHELLS | SOURCES and reads_stdin_commands(run, stdin):
            rows.append(("stdin-shell", run[0].rsplit("/", 1)[-1]))
        command_at = run_command_index(words, GIT_RUN_WRAPPERS)
        for i, word in enumerate(words):
            if i == command_at and EXPANDED_GIT.fullmatch(word):
                sub, rest = git_subcommand_args(["git"] + words[i + 1:])
                unknown = unknown_global_option(words[i + 1:len(words) - len(rest) - (1 if sub else 0)])
                if unknown:
                    rows.append(("gopts", unknown))
                # 不當成 git 讀進 call 列：gitdirs 讀不出這種命令字的目標，兩邊讀法對不上會漏
                if {sub, *rest} & {"push", "commit", "add"}:
                    rows.append(("unreadable", word))
                continue
            if word.rsplit("/", 1)[-1] != "git":
                continue
            sub, rest = git_subcommand_args(words[i:])
            if i == 0 and UNREADABLE_SUBCOMMAND.search(sub):
                rows.append(("unreadable", sub))
            rows.append(("call", sub, " ".join(rest)))
            unknown = unknown_global_option(words[i + 1:len(words) - len(rest) - (1 if sub else 0)])
            runs = i == command_at or (i > 0 and words[i - 1] in FIND_EXEC)
            if unknown and (runs or {sub, *rest} & {"push", "commit", "add"}):
                rows.append(("gopts", unknown))
    excludes = emptied_add_excludes(command)
    if excludes:
        rows.append(("addexcludes", str(excludes)))
    return rows


def main(mode: str, text: str, args: list[str]) -> int:
    if mode == "gitdirs":
        if len(args) != 1:
            print("cmdsegments: gitdirs 要一個參數 <cwd>，拿到 %r" % args, file=sys.stderr)
            return 2
        try:
            rows = git_dirs(text, args[0], args[0])
        except MissingDirError as e:
            print(e.directory)
            print("cmdsegments: %s" % e, file=sys.stderr)
            return 3
        except AliasReadError as e:
            print("cmdsegments: %s" % e, file=sys.stderr)
            return 1
        for sub, word, expansion, target, git_dir, env, scan, work_tree, after_other, seg in rows:
            print("\x1f".join((sub, word, expansion.replace("\x1f", " "), target or "", git_dir or "", ",".join(sorted(env)),
                               "1" if scan else "", work_tree or "", "1" if after_other else "",
                               seg.replace("\x1f", " ").replace(WRITE_SUBST, "$(…)"))))
        return 0
    if mode == "gitcalls" and not args:
        try:
            rows = git_calls(text)
        except SkeletonError as e:
            print("cmdsegments: %s" % e, file=sys.stderr)
            return 1
        except BraceLimitError as e:
            rows = [("braces", str(e))]
        for row in rows:
            print("\x1f".join(field.replace("\x1f", " ").replace("\n", " ") for field in row))
        return 0
    if args and (mode not in ("pushargs", "pushunlisted", "pushrecurse") or len(args) > 1):
        print("cmdsegments: %s 不吃參數（pushargs、pushunlisted 與 pushrecurse 吃一個別名展開），拿到 %r" % (mode, args), file=sys.stderr)
        return 2
    try:
        if mode == "split":
            lines = split_text(text, SPLIT_SUBST)
        elif mode == "writes":
            lines = [t for seg in split_text(text, WRITE_SUBST) for t in segment_command(seg)[1]]
        elif mode == "segment":
            kind, targets = segment_command(text.strip())
            lines = [kind] + targets
        elif mode == "piped":
            lines = piped_to_exec(text)
        elif mode == "filters":
            lines = filter_commands(text)
        elif mode == "pushargs":
            lines = push_args(text.strip(), args[0] if args else "")
        elif mode == "pushunlisted":
            lines = [push_unlisted(text.strip(), args[0] if args else "")]
        elif mode == "pushrecurse":
            lines = [push_recurse(text.strip(), args[0] if args else "")]
        else:
            print("cmdsegments: 不認得的模式 %r（split、writes、segment、piped、filters、gitdirs、gitcalls、pushargs、pushunlisted 或 pushrecurse）" % mode, file=sys.stderr)
            return 2
    except BraceLimitError as e:
        print("cmdsegments: %s" % e, file=sys.stderr)
        return 1
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("用法：cmdsegments.py split|writes|segment|piped|filters|pushargs|pushunlisted|pushrecurse|gitcalls|gitdirs <cwd>（stdin 一條指令骨架或一段指令；filters 與 gitcalls 讀原始指令）", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.stdin.read(), sys.argv[2:]))
