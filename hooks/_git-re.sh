# git 指令的比對樣式，hooks/security-guard.sh 與 hooks/opsx-grant-gate.sh 共用。只定義變數，不讀 stdin、不需要 python。
# git 與子命令之間可以夾全域選項：-C <dir>、-c k=v、--git-dir[=]x、--work-tree[=]x、--no-pager 這類旗標。
GIT_TOK='([^[:space:]\\]|\\.)+'
GIT_GOPT="(-C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env|--exec-path|--attr-source)[[:space:]]+${GIT_TOK}|--[a-z][a-z-]*(=${GIT_TOK})?|-[A-Za-z]"
# git(1) 列出的全域選項（加上手冊已拿掉的 --super-prefix 與沒寫在 OPTIONS 的 --list-cmds）。清單外的長選項吃不吃下一個字不知道，
# 認不出哪個字是子命令，security-guard 用這份清單擋下它們
GIT_KNOWN_OPT="(-C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env|--exec-path|--attr-source)[[:space:]]+${GIT_TOK}"
GIT_KNOWN_OPT+="|--(git-dir|work-tree|namespace|super-prefix|config-env|exec-path|attr-source|list-cmds)=${GIT_TOK}"
GIT_KNOWN_OPT+="|--(version|help|exec-path|html-path|man-path|info-path|paginate|no-pager|bare|no-replace-objects|no-lazy-fetch|no-optional-locks|no-advice|literal-pathspecs|glob-pathspecs|noglob-pathspecs|icase-pathspecs)"
GIT_KNOWN_OPT+="|-[A-Za-z]"
# 後面直接接子命令名，例如 "${GIT_PRE}commit"
GIT_PRE="git(([[:space:]]+(${GIT_GOPT}))*)[[:space:]]+"
GIT_PUSH="${GIT_PRE}push"

# 一次性的別名與設定注入，同一組寫法也在 hooks/openspec-commit-gate.sh 的 alias_re、env_alias_re。
# git 這個字可以從哪裡開始：行首，或括號、|、&、反引號這類不會是字的一部分的字元之後；反斜線與路徑寫成的 git 也算命令字
GIT_AT='(^|[^[:alnum:]_./-])(\\|[^[:space:];&|()`$]*/)?'
GIT_WORD="${GIT_AT}git"
# 子命令到此為止：空白、指令分隔、括號、重導向或行尾
GIT_SUB_END='([[:space:];&|()`<>]|$)'
# 單獨一個 git 字：後面接空白、指令分隔或行尾，/tmp/gitcfg 不算
GIT_CMD="${GIT_WORD}([[:space:];&|)]|\$)"
# 設定鍵不分大小寫；include.path 與 includeIf.<條件>.path 讀進的設定檔裡可以有別名。鍵以引號、$、` 或反斜線開頭時骨架讀不出鍵，也算
GIT_INJECT_KEY='([Aa][Ll][Ii][Aa][Ss]\.|[Ii][Nn][Cc][Ll][Uu][Dd][Ee]([Ii][Ff]\.[^[:space:];&|]*)?\.[Pp][Aa][Tt][Hh]|["'"'"'$`\\])'
GIT_INJECT_OPT="${GIT_WORD}(([[:space:]]+(${GIT_GOPT}))*)[[:space:]]+(-c[[:space:]]+${GIT_INJECT_KEY}|--config-env([[:space:]=]|\$))"
# GIT_CONFIG_* 賦值只在命令位置算：前綴賦值與 env 要在同一個指令裡接著 git，export 這類設定指令另外要整條指令裡有 git
GIT_CFG_NAME='GIT_CONFIG_(COUNT|PARAMETERS|GLOBAL|SYSTEM|KEY_[0-9]+|VALUE_[0-9]+)'
GIT_CFG_VAR="${GIT_CFG_NAME}\+?="
# export 這類指令的參數可以只寫名字：名字後面接 =、+=、空白、指令分隔或行尾，GIT_CONFIG_COUNTER 不算
GIT_CFG_ARG="${GIT_CFG_NAME}([=+[:space:];&|)]|\$)"
GIT_NV='[A-Za-z_][A-Za-z0-9_]*\+?=[^[:space:];&|]*[[:space:]]+'
# 命令字前的前綴跟 bin/lib/cmdsegments.py 的 strip_prefixes 一致：那邊略過而這裡不認得的前綴，會讓設定注入漏掉
GIT_CMD_POS="(^|[;&|({])[[:space:]]*((then|do|else|elif|if|while|until|noglob|nocorrect|-|!)[[:space:]]+|time([[:space:]]+-p+)*([[:space:]]+--)?[[:space:]]+|command([[:space:]]+-p+)*([[:space:]]+--)?[[:space:]]+|builtin([[:space:]]+--)?[[:space:]]+)*"
# 包裝指令跑後面的整條指令，前綴賦值與 env 寫在它們後面也一樣生效；security-guard.sh 的 GIT_FIRST 用同一份
GIT_WRAP_WORD='(sudo|nohup|exec|nice)'
GIT_WRAP="${GIT_WRAP_WORD}([[:space:]]+-[^[:space:]]+)*[[:space:]]+"
GIT_INJECT_ENV="${GIT_CMD_POS}(${GIT_WRAP})*(env([[:space:]]+[^;&|]*)?[[:space:]]+)?(${GIT_NV})*${GIT_CFG_VAR}[^;&|]*${GIT_CMD}"
GIT_INJECT_EXPORT="${GIT_CMD_POS}(export|declare|typeset|readonly|local)[[:space:]]+([^[:space:];&|]+[[:space:]]+)*${GIT_CFG_ARG}"
