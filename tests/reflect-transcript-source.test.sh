#!/usr/bin/env bash
# reflect §1 取得被審 transcript 的順序：原檔，讀不動就抽取（卡上跑 opsx transcript-extract、沒卡交 ! sh），做不到才用標明來源的自述摘要。
# 驗收：openspec/changes/reflect-extract-cmd/specs/reflect-transcript-source/spec.md（退路交卡的紀錄檔、讀不動時先抽取不停下）；
# 卡上跑 opsx transcript-extract、不開 gate 的斷言見 tests/reflect-transcript.test.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

S1="$FX/reflect-s1"
awk '/^## 1\./{on=1;next} /^## 2\./{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$S1"
[ -s "$S1" ] || fail "reflect 沒有 ## 1. 一節"

# 驗收：transcript 目錄看 CLAUDE_CONFIG_DIR（正例）、不再只寫死預設目錄（反例）
assert_grep 'CLAUDE_CONFIG_DIR' "$S1"
assert_grep '"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"' "$S1"
assert_not_grep 'ls -t ~/.claude/projects' "$S1"
H="$FX/harness-transcript"
grep -F 'Transcripts in' "$OPSX_ROOT/references/harness-claude-code.md" > "$H"
assert_grep 'CLAUDE_CONFIG_DIR' "$H"
assert_grep '~/.claude' "$H"

# 驗收：transcript 讀不動時先抽取（正例）、讀得動時直接交原檔（反例）
assert_grep 'jq ' "$S1"
assert_grep 'When Read cannot open the transcript' "$S1"
assert_grep 'When Read can open it, pass that file to the reviewers' "$S1"
# 卡名與 projects 資料夾的 <slug> 分開（reflect-extract-cmd R1.3）
assert_grep 'opsx transcript-extract <card slug>' "$S1"
assert_grep '`<card slug>` is the card name on the router line' "$S1"
assert_not_grep 'opsx transcript-extract <slug>' "$S1"
assert_not_grep 'openspec/changes/<slug>/' "$S1"
# 輸出檔寫成展開後的絕對路徑：跑指令的人（協調者或使用者終端機）跟讀檔的 pane 的 $TMPDIR 可能不同
assert_grep '<absolute tmp dir>/<session>-text.jsonl' "$S1"
assert_not_grep '> \$TMPDIR/' "$S1"
# 兩個路徑加引號，抽取成功才印 EXTRACT_OK（D15、D16）
assert_grep '"<path>" > "<absolute tmp dir>/<session>-text.jsonl" && echo EXTRACT_OK' "$S1"

# 有卡跑 opsx transcript-extract，沒卡交 ! 指令（D8）
# reflect-sub-and-interactive specs/reflect-transcript-source：有卡看最近一行 router 行點名的卡，不看派工模式（D3）
CD="$FX/card-detect"
awk -v RS= '/^\*\*Does this pane work a card\?\*\*/' "$S1" > "$CD"
[ -s "$CD" ] || fail "§1 要有「**Does this pane work a card?**」開頭的判斷段"
# interactive 卡也算有卡（正例）：平行流程行的「卡 <card slug>」
assert_grep 'the newest router line names one' "$CD"
assert_grep '`opsx 平行流程：reflect · 卡 <card slug> · Read …`' "$CD"
# archive 照讀 reflect 時從主流程行拿卡名（正例）
assert_grep '`opsx：<stage> · <card slug> · …`' "$CD"
assert_grep 'as it does when archive reads this skill directly' "$CD"
# 主流程行沒對到卡時不算有卡（反例）
assert_grep '`沒有對到卡` in that place names no card' "$CD"
# 派工模式不決定有沒有卡（反例）
assert_grep 'The dispatch mode (`autopilot：`, `interactive：` or none) does not decide it' "$CD"
assert_not_grep 'router line carries `autopilot：`' "$S1"
assert_not_grep 'When this pane works a card (the router line' "$S1"
# 子 change 卡名找 subs 資料夾（正例）、不拼成頂層資料夾（反例）（D1）
assert_grep '`st_card_dir` in `bin/lib/stage.sh`' "$CD"
assert_grep 'a card slug `<main>--<sub>` is the sub-change folder `<main checkout>/openspec/changes/<main>/subs/<sub>/`' "$CD"
assert_grep 'any other card slug is `<main checkout>/openspec/changes/<card slug>/`' "$CD"
cd_line=$(grep -n 'Does this pane work a card' "$S1" | head -1 | cut -d: -f1)
ex_line=$(grep -n 'opsx transcript-extract <card slug>' "$S1" | head -1 | cut -d: -f1)
[ "$cd_line" -lt "$ex_line" ] || fail "有卡的判斷段（第 $cd_line 行）要寫在跑抽取（第 $ex_line 行）之前"
# 沒卡時交短的 ! sh，長指令貼上會折行（D18）
assert_grep '! sh ~/.local/state/opsx/reflect-extract.sh' "$S1"
assert_not_grep 'hand the user the same command as' "$S1"
# 所有 placeholder 都要填（D19）
assert_grep 'filling in every placeholder (`<opsx root>`, `<path>`, `<session>` and `<absolute tmp dir>`)' "$S1"
assert_not_grep 'placeholders filled in' "$S1"
# 沒卡時等使用者回覆，跑完讀抽出的檔
assert_grep 'stop and wait for the user to say whether they ran it' "$S1"
assert_grep 'Once the user has run it' "$S1"
EXP="$FX/extract-para"; BANG="$FX/bang-para"
awk -v RS= '/opsx transcript-extract <card slug> --prompt/' "$S1" > "$EXP"
awk -v RS= '/! sh ~\/.local\/state\/opsx\/reflect-extract.sh/' "$S1" > "$BANG"
[ -s "$EXP" ] || fail "§1 要有跑 opsx transcript-extract 的段落"
[ -s "$BANG" ] || fail "§1 要有交 ! sh 的段落"
# 卡上抽取失敗、有人在 pane 時改交 ! sh（正例）（R1.1）
assert_grep 'otherwise extract this session'"'"'s transcript with `! sh` as in the next paragraph' "$EXP"
assert_grep 'Without a card, and on a card whose `opsx transcript-extract` exits non-zero' "$BANG"
# autopilot 沒卡時不交 ! sh、直接用自述（正例）；autopilot 不停下等 ! sh（反例）（R2.1，D7）
assert_grep 'when the router line has `autopilot：`, go straight to the fallback below' "$EXP"
assert_grep 'When the router line has `autopilot：`, skip the `! sh`' "$BANG"
assert_grep 'do not hand the `! sh` and do not stop' "$BANG"
# 停下等的那一段自己帶 autopilot 例外，不靠前一段指過來（R3.1）
STOP="$FX/stop-para"
awk -v RS= '/wait for the user to say whether they ran it/' "$S1" > "$STOP"
[ -s "$STOP" ] || fail "§1 要有停下等使用者跑 ! sh 的段落"
assert_grep 'Unless the router line has `autopilot：`, stop and wait for the user to say whether they ran it' "$STOP"
assert_not_grep 'skip this paragraph and the next' "$BANG"
# 截短長度的用意（D9）
assert_grep '400- and 300-character cuts' "$S1"
# thinking 不留（D11）
assert_grep 'Thinking blocks are dropped' "$S1"

# 驗收：抽取做不到才用自述摘要並標明來源（正例）、不在抽取前就用自述摘要（反例）
assert_grep '摘要來源：被審 agent 自述，未對照 transcript' "$S1"
assert_not_grep 'pass a tight digest of the session instead' "$S1"
extract_line=$(grep -n 'When Read cannot open the transcript' "$S1" | head -1 | cut -d: -f1)
label_line=$(grep -n '摘要來源：被審 agent 自述' "$S1" | head -1 | cut -d: -f1)
[ "$extract_line" -lt "$label_line" ] || fail "自述摘要（第 $label_line 行）要寫在抽取（第 $extract_line 行）之後"
first_digest=$(grep -n 'digest' "$S1" | head -1 | cut -d: -f1)
[ "$first_digest" -gt "$extract_line" ] || fail "抽取（第 $extract_line 行）之前不能提 digest（第 $first_digest 行）"
# 退路從「Only when the transcript cannot be used」那段起：第一段是條件，之後有卡、沒卡各一段
FBR="$FX/fallback-region"
awk '/^Only when the transcript cannot be used/{on=1} on' "$S1" > "$FBR"
[ -s "$FBR" ] || fail "§1 要有「Only when the transcript cannot be used」開頭的退路段"
FB="$FX/fallback"; CARD="$FX/fallback-card"; NOCARD="$FX/fallback-nocard"
awk -v RS= 'NR==1' "$FBR" > "$FB"
split_branches() { # <退路段> <有卡段輸出> <沒卡段輸出>
  awk -v RS= '/^When this pane works a card/' "$1" > "$2"
  awk -v RS= '/^Without a card/' "$1" > "$3"
}
split_branches "$FBR" "$CARD" "$NOCARD"
[ -s "$CARD" ] || fail "退路要有「When this pane works a card」開頭的有卡段"
[ -s "$NOCARD" ] || fail "退路要有「Without a card」開頭的沒卡段"
assert_grep 'no candidate matches' "$FB"
assert_grep 'extracted file is missing' "$FB"
assert_grep 'does not run' "$FB"
# 抽出檔有大小上限，退路實際會觸發（D10）
assert_grep 'larger than 2 MB' "$FB"
assert_grep 'no `EXTRACT_OK`' "$FB"
assert_grep 'opsx transcript-extract` exits non-zero' "$FB"
# 卡上抽取失敗不直接落到自述（反例）（R1.1）：抽取失敗只在 autopilot 才直接是退路條件
assert_grep '`opsx transcript-extract` exits non-zero and the router line has `autopilot：`' "$FB"
assert_not_grep '`opsx transcript-extract` exits non-zero,' "$FB"
# autopilot 沒卡也是退路條件（R2.1，D7）
assert_grep 'Read cannot open the transcript and the router line has `autopilot：` and names no card' "$FB"
assert_not_grep ', the router line has `autopilot：` and names no card' "$FB"
assert_grep 'extracted file is missing or empty' "$FB"
assert_not_grep 'too large to read in parts' "$S1"

# 驗收：卡上的退路交卡的紀錄檔（正例）、沒卡時退路只有自述（反例）（reflect-extract-cmd D1）
assert_grep '`report.md`, `decisions.tsv`, `gates.md` and `tasks.md`' "$CARD"
assert_grep 'in the card'"'"'s folder' "$CARD"
assert_not_grep 'openspec/changes/<card slug>/' "$CARD"
assert_grep 'absolute paths' "$CARD"
# 主卡退路一起交子 change 的紀錄（正例）、沒有 subs 的卡不多交（反例）（D4）
assert_grep 'when that folder has a `subs/` folder, in each `subs/<sub>/` folder under it as well' "$CARD"
assert_grep 'short digest' "$CARD"
assert_grep 'in parts with `offset` and `limit`' "$CARD"
assert_grep '摘要來源：卡的 <the files you passed> 與被審 agent 自述，未對照 transcript' "$CARD"
card_line=$(grep -n '摘要來源：卡的' "$S1" | head -1 | cut -d: -f1)
[ "$extract_line" -lt "$card_line" ] || fail "卡上退路（第 $card_line 行）要寫在抽取（第 $extract_line 行）之後"
# 有卡段不用沒卡的標籤，沒卡段不交卡檔；把兩段對調要紅
branches_ok() {
  grep -qF '摘要來源：卡的 <the files you passed>' "$1" && ! grep -qF '摘要來源：被審 agent 自述' "$1" \
    && grep -qF '摘要來源：被審 agent 自述，未對照 transcript' "$2" && ! grep -qF 'report.md' "$2" \
    && ! grep -qF '摘要來源：卡的' "$2" && ! grep -qF '找不到卡的紀錄' "$2"
}
branches_ok "$CARD" "$NOCARD" || fail "有卡段要交卡檔、用卡的標籤；沒卡段只有自述標籤"
# 把退路段的有卡、沒卡兩段開頭對調成副本，用同一套切段與斷言跑，要失敗（R2.2）
SWAP="$FX/fallback-swapped"
sed -e 's/^When this pane works a card/@@NOCARD@@/' -e 's/^Without a card/When this pane works a card/' -e 's/^@@NOCARD@@/Without a card/' "$FBR" > "$SWAP"
cmp -s "$FBR" "$SWAP" && fail "對調副本跟原退路段一樣，沒對調到"
split_branches "$SWAP" "$FX/swap-card" "$FX/swap-nocard"
[ -s "$FX/swap-card" ] && [ -s "$FX/swap-nocard" ] || fail "對調副本切不出兩段"
branches_ok "$FX/swap-card" "$FX/swap-nocard" && fail "有卡段與沒卡段對調後仍過，斷言分不出兩條分支"
# 驗收：卡的紀錄檔有缺時只交存在的（Scenario Outline）（D2）
# 四份都在：四個檔都列在標籤可填的清單裡
assert_grep 'pass only those that exist' "$CARD"
# 缺 report.md：標籤只列交出的檔
assert_grep 'listing only the files you passed' "$CARD"
# 四份都缺：有卡段用寫明找過哪裡的標籤（D6，gate logic-map-undecided-r1 1A）
assert_grep 'none of the four exists in any folder you looked in' "$CARD"
# 找不到紀錄時列出每個找過的資料夾（Scenario Outline）（D2）：c、m--s 各列自己的資料夾，有 subs 的主卡列主卡與每個子 change
assert_grep '摘要來源：找不到卡的紀錄（找過 <every folder you looked in>），被審 agent 自述，未對照 transcript' "$CARD"
assert_not_grep '<the folder you looked in>' "$CARD"
assert_grep 'listing the card'"'"'s folder and every `subs/<sub>/` folder you looked in' "$CARD"

# 句意綁死（R4.1）：片語斷言擋不住加一句改掉意思，改比整句；用改壞的副本證明會紅
sentence() { # <檔> <句中片語>：印出含該片語的整句（以「. 」切句）
  awk -v k="$2" '{ n = split($0, a, /\. /); for (i = 1; i <= n; i++) if (index(a[i], k)) print a[i] }' "$1"
}
SUBS_S='When this pane works a card, look for the card'"'"'s `report.md`, `decisions.tsv`, `gates.md` and `tasks.md` in the card'"'"'s folder and, when that folder has a `subs/` folder, in each `subs/<sub>/` folder under it as well'
NONE_S='When none of the four exists in any folder you looked in, have the reviewed agent write a tight digest of the session instead, and open both with `摘要來源：找不到卡的紀錄（找過 <every folder you looked in>），被審 agent 自述，未對照 transcript`, listing the card'"'"'s folder and every `subs/<sub>/` folder you looked in, so a wrong folder shows in the label.'
sentences_ok() { # <有卡段>
  [ "$(sentence "$1" 'when that folder has a `subs/` folder')" = "$SUBS_S" ] \
    && [ "$(awk -v RS= '{ i = index($0, "When none of the four exists"); if (i) print substr($0, i) }' "$1")" = "$NONE_S" ]
}
sentences_ok "$CARD" || fail "有卡段的「沒有 subs 不多交」與「找不到紀錄列出找過的資料夾」兩句要跟規格的句子一字不差"
sed 's/ in each `subs\/<sub>\/` folder under it as well/ in each `subs\/<sub>\/` folder under it as well, and with no `subs\/` folder in every sibling card folder/' "$CARD" > "$FX/card-mut-subs"
sed 's/listing the card'"'"'s folder and every `subs\/<sub>\/` folder you looked in/listing only the card'"'"'s folder and every `subs\/<sub>\/` folder you looked in/' "$CARD" > "$FX/card-mut-none"
cmp -s "$CARD" "$FX/card-mut-subs" && fail "改壞副本（沒有 subs）沒改到"
cmp -s "$CARD" "$FX/card-mut-none" && fail "改壞副本（找過的資料夾）沒改到"
sentences_ok "$FX/card-mut-subs" && fail "沒 subs 時多找別的卡資料夾，整句斷言仍過"
sentences_ok "$FX/card-mut-none" && fail "標籤只列卡資料夾，整句斷言仍過"

# 抽取段與退路段的有卡條件只有「works a card」，由「Does this pane work a card?」定義（R4.1）
EXP_S='When this pane works a card, run `opsx transcript-extract <card slug> --prompt '"'"'<first line of the opening prompt>'"'"'` as its own Bash command'
cond_ok() { # <抽取段> <有卡段> <沒卡段>
  [ "$(sentence "$1" 'opsx transcript-extract <card slug> --prompt')" = "$EXP_S" ] \
    && case "$(head -c 40 "$2")" in 'When this pane works a card, look for '*) true ;; *) false ;; esac \
    && case "$(head -c 70 "$3")" in 'Without a card, have the reviewed agent'*) true ;; *) false ;; esac
}
cond_ok "$EXP" "$CARD" "$NOCARD" || fail "抽取段、退路有卡段、沒卡段要以「works a card」／「Without a card」直接開頭，不另加條件"
sed 's/^When this pane works a card, run/When this pane works a card and the router line has `autopilot：`, run/' "$EXP" > "$FX/exp-mut"
sed 's/^When this pane works a card, look for/When this pane works a card and was dispatched, look for/' "$CARD" > "$FX/card-mut-cond"
cmp -s "$EXP" "$FX/exp-mut" && fail "改壞副本（抽取段條件）沒改到"
cmp -s "$CARD" "$FX/card-mut-cond" && fail "改壞副本（有卡段條件）沒改到"
cond_ok "$FX/exp-mut" "$CARD" "$NOCARD" && fail "抽取段加上 autopilot 條件，有卡條件斷言仍過"
cond_ok "$EXP" "$FX/card-mut-cond" "$NOCARD" && fail "有卡段加上派工條件，有卡條件斷言仍過"
assert_grep 'Does this pane work a card?\*\* It does when the newest router line names one' "$CD"
assert_eq "$(grep -c 'works a card' "$S1" | tr -d ' ')" "2" "「works a card」只出現在抽取段與退路有卡段：$(grep -n 'works a card' "$S1")"

# 驗收：卡上的退路讓 reviewer 與 synthesizer 用得到卡檔（R1.1）
S2="$FX/reflect-s2"; S3="$FX/reflect-s3"
awk '/^## 2\./{on=1;next} /^## 3\./{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$S2"
awk '/^## 3\./{on=1;next} /^## 4\./{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$S3"
assert_grep 'On the card fallback of §1, put the absolute paths of the card files you passed in `<ABSOLUTE_PATH>`, one per line' "$S2"
assert_grep 'the §1 label followed by the short digest in `<DIGEST IF FILE PATH UNAVAILABLE>`' "$S2"
assert_not_grep 'substituting the transcript path or digest where marked' "$S2"
assert_grep 'On the card fallback of §1, put the §1 label on its own line right above `Reviewer outputs:`' "$S3"
for lens in judgment divergent tooling; do
  TPL="$OPSX_ROOT/skills/reflect/references/$lens-reviewer.md"
  assert_grep 'When the digest below opens with `摘要來源：卡的`, <ABSOLUTE_PATH> lists the card'"'"'s record files instead of a transcript' "$TPL"
  assert_grep 'Read each file in parts with `offset` and `limit`' "$TPL"
  # 只認紀錄寫明跑過的，只被提到的與併入項原文不算（D7，gate logic-map-undecided-r2 1A）
  assert_grep 'a skill also counts as used when the card'"'"'s records show it ran: a stage row in `decisions.tsv` or a checked item in `tasks.md`' "$TPL"
  assert_grep 'A skill the records only mention does not count' "$TPL"
  assert_grep 'a `decisions.tsv` row whose actor is `系統` and whose text starts with `併入`' "$TPL"
  assert_not_grep 'names it' "$TPL"
done
SYN="$OPSX_ROOT/skills/reflect/references/synthesizer.md"
grep -F 'Skill-was-used' "$SYN" > "$FX/syn-used"
# synthesizer 看標籤的位置跟 §3 放標籤的位置是同一個（R2.1）
where=$(grep -oF 'right above `Reviewer outputs:`' "$S3" | head -1)
[ -n "$where" ] || fail "§3 要寫明標籤放在 Reviewer outputs: 正上方"
assert_grep "When the line $where starts with \`摘要來源：卡的\`" "$FX/syn-used"
assert_not_grep 'input opens with' "$FX/syn-used"
assert_grep 'counts as invoked' "$FX/syn-used"
assert_grep 'records show it ran' "$FX/syn-used"
assert_grep 'only mention' "$FX/syn-used"
assert_grep '`併入`' "$FX/syn-used"
assert_not_grep 'names, or' "$FX/syn-used"

# 抽取指令真的能跑：留文字、tool_use 名稱與截短的 tool_result，content 缺漏也不中止
long=$(printf '%0600d' 0)
T="$FX/t.jsonl"
cat > "$T" <<EOF
{"type":"user","message":{"content":"hello"}}
{"type":"us
{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"THINK_MARKER"},{"type":"text","text":"hi"},{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"${long}TAIL_MARKER"}]}}
{"type":"user"}
{"type":"system","subtype":"x"}
EOF
# 抽取指令引用共用的 filter 與 pattern 檔（transcript-redact），<opsx root> 換成這份 plugin 的根目錄來跑
cmd=$(grep '^jq -c -R --rawfile pats ' "$S1" | head -1 | sed 's/ "<path>".*//')
[ -n "$cmd" ] || fail "§1 找不到 jq -c -R --rawfile pats … 指令"
cmd="${cmd//<opsx root>/$OPSX_ROOT}"
out="$FX/out.jsonl"
eval "$cmd \"\$T\"" > "$out" || fail "抽取指令跑不起來：$cmd"
assert_eq "$(wc -l < "$out" | tr -d ' ')" "3" "留 hello、hi＋tool_use、截短的 tool_result 三行"
assert_grep '"hello"' "$out"
assert_grep '\[tool\] Bash' "$out"
assert_grep '\[result error\] 000' "$out"
assert_not_grep 'TAIL_MARKER' "$out"
assert_not_grep 'THINK_MARKER' "$out"
assert_not_grep '"system"' "$out"

# 驗收：slug 把所有非英數字元換成 -（正例）；slug 不再只換 / 和 .（反例）
assert_grep 'each character that is not an ASCII letter or digit changed to `-`' "$H"
assert_grep '`/Users/you/my_proj` is `-Users-you-my-proj`' "$H"
assert_not_grep 'each `/` and `.` changed to `-`' "$H"
assert_not_grep 'each `/` and `.` changed to `-`' "$S1"
P1="$FX/pickup-step1"
grep -F '1. Locate the prior trail.' "$OPSX_ROOT/skills/pickup/SKILL.md" > "$P1"
[ -s "$P1" ] || fail "pickup 沒有步 1「Locate the prior trail」"
assert_not_grep 'each `/` and `.` changed to `-`' "$P1"
slug() { printf '%s' "$1" | sed 's/[^a-zA-Z0-9]/-/g'; }
assert_eq "$(slug /Users/you/proj)" "-Users-you-proj"
assert_eq "$(slug /Users/me/code_dir/opsx-workflow)" "-Users-me-code-dir-opsx-workflow"
assert_eq "$(slug /Users/me/repo/.claude/worktrees/x)" "-Users-me-repo--claude-worktrees-x"
assert_eq "$(slug '/Users/me/my proj')" "-Users-me-my-proj"

# 驗收：用 session id 找檔（正例）；session id 找不到才比對第一個 user 行（反例）
assert_grep 'CLAUDE_CODE_SESSION_ID' "$S1"
sid_line=$(grep -n 'CLAUDE_CODE_SESSION_ID' "$S1" | head -1 | cut -d: -f1)
ls_line=$(grep -n 'ls -t' "$S1" | head -1 | cut -d: -f1)
[ "$sid_line" -lt "$ls_line" ] || fail "session id 找檔（第 $sid_line 行）要寫在 ls -t（第 $ls_line 行）之前"
assert_grep 'Only when `CLAUDE_CODE_SESSION_ID` is not set or that file does not exist' "$S1"
assert_not_grep 'read the first JSONL line' "$S1"
assert_not_grep 'message.content\[0\].text' "$S1"

# session id 路徑寫成 ls 指令：Read 不展開環境變數
assert_grep 'ls "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/$CLAUDE_CODE_SESSION_ID.jsonl"' "$S1"
assert_not_grep 'after a resume moved the session' "$S1"

# 驗收：比對開場 prompt 的 jq 指令取得到字串與區塊兩種 content；開頭的 caveat 行、多行 prompt、後面的 user 行都不影響
match=$(grep '^jq -r -R ' "$S1" | head -1)
[ -n "$match" ] || fail "§1 找不到 jq -r -R 開頭的比對指令"
case "$match" in *'"<candidate>" | head -1') ;; *) fail "比對指令要以 \"<candidate>\" | head -1 結尾：$match";; esac
assert_grep 'isMeta' "$S1"
assert_not_grep "contains the conversation's opening user prompt" "$S1"
assert_grep 'first line of the opening prompt' "$S1"
# 驗收：多個候選印出同一行時取最新的那個（D7）
TIE="$FX/tie"
grep -F 'first line of the opening prompt' "$S1" > "$TIE"
assert_grep 'several candidates print the same line' "$TIE"
assert_grep 'newest' "$TIE"
# slash command 開場拿指令名比（D10）
assert_grep "compare the command's name" "$TIE"
printf '%s\n' \
  '{"type":"last-prompt","lastPrompt":"x"}' \
  '{"type":"mode","mode":"default"}' \
  '{"type":"user"}' \
  '{"type":"us' \
  '{"type":"user","isMeta":true,"message":{"content":"<local-command-caveat>CAVEAT_MARKER</local-command-caveat>"}}' > "$FX/head.jsonl"
LATER='{"type":"user","message":{"content":"LATER_MARKER"}}'
cp "$FX/head.jsonl" "$FX/str.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"OPEN_MARKER please"}}' "$LATER" >> "$FX/str.jsonl"
cp "$FX/head.jsonl" "$FX/arr.jsonl"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"text","text":"OPEN_MARKER please"}]}}' "$LATER" >> "$FX/arr.jsonl"
cp "$FX/head.jsonl" "$FX/res.jsonl"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","content":"r"},{"type":"text","text":"OPEN_MARKER please"}]}}' "$LATER" >> "$FX/res.jsonl"
cp "$FX/head.jsonl" "$FX/multi.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"OPEN_MARKER please\nSECOND_LINE"}}' "$LATER" >> "$FX/multi.jsonl"
# 開場以換行開頭仍印出第一行文字（D9）
cp "$FX/head.jsonl" "$FX/lead.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"\nOPEN_MARKER please"}}' "$LATER" >> "$FX/lead.jsonl"
# 本地指令行在開場 prompt 之前時略過（D12）
cp "$FX/head.jsonl" "$FX/local.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"<command-name>/sandbox</command-name>\n<command-message>sandbox</command-message>"}}' '{"type":"user","message":{"content":"<local-command-stdout>Sandbox enabled</local-command-stdout>"}}' '{"type":"user","message":{"content":"OPEN_MARKER please"}}' "$LATER" >> "$FX/local.jsonl"
# `!` 開場的 bash-input、bash-stdout 行也略過（D14 通則）
cp "$FX/head.jsonl" "$FX/bang.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"<bash-input>ls</bash-input>"}}' '{"type":"user","message":{"content":"<bash-stdout>a.txt</bash-stdout><bash-stderr></bash-stderr>"}}' '{"type":"user","message":{"content":"OPEN_MARKER please"}}' "$LATER" >> "$FX/bang.jsonl"
for f in str arr res multi lead local bang; do
  got=$(eval "${match//\"<candidate>\"/\"\$FX/$f.jsonl\"}")
  assert_eq "$got" "OPEN_MARKER please" "比對指令在 $f.jsonl 上只印開場 prompt 的第一行（${match}）"
done
# slash command 開場不被略過，印出 <command-message> 那行
cp "$FX/head.jsonl" "$FX/slash.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"<command-message>opsx-workflow:apply</command-message>\n<command-name>/opsx-workflow:apply</command-name>"}}' "$LATER" >> "$FX/slash.jsonl"
got=$(eval "${match//\"<candidate>\"/\"\$FX/slash.jsonl\"}")
assert_eq "$got" "<command-message>opsx-workflow:apply</command-message>" "slash command 開場要印出 <command-message> 行"
assert_grep 'local commands' "$S1"

# 驗收：Read 因任何原因打不開都抽取（正例）；不只在檔太大時才抽取（反例）
OPEN="$FX/open-cond"
grep -F 'When Read cannot open the transcript' "$S1" > "$OPEN"
assert_grep 'too large' "$OPEN"
assert_grep 'permission' "$OPEN"
assert_grep 'does not exist' "$OPEN"
assert_not_grep 'When Read refuses the transcript because it is too large' "$S1"
assert_grep 'the command fails' "$FB"

# --- board-driven-automation/subs/docs-lead-reflect-text specs/reflect-transcript-source、specs/transcript-root ---
# 退路分兩份清單：session 檔一行、subagent 檔一行，各取 10 個
grep -E '^ls -t .*\*\.jsonl .*\| head -10$' "$S1" > "$FX/list-session"
grep -E '^find .*subagents.*\| head -10$' "$S1" > "$FX/list-sub"
[ "$(wc -l < "$FX/list-session" | tr -d ' ')" = 1 ] || fail "退路要有一行只列 session 檔的 ls -t"
[ "$(wc -l < "$FX/list-sub" | tr -d ' ')" = 1 ] || fail "退路要有一行用 find 列 subagent 檔"
grep -qF 'subagents' "$FX/list-session" && fail "session 那行不能混進 subagent 檔"
CFG="$FX/cfg"; P="$CFG/projects/S"; mkdir -p "$P/other/subagents"
touch -t 202601010000 "$P/one.jsonl"
for i in 1 2 3 4 5 6 7 8 9 10 11; do touch -t 2026010201$(printf '%02d' "$i") "$P/other/subagents/c$i.jsonl"; done
sed 's/<slug>/S/g' "$FX/list-session" > "$FX/run-session"; sed 's/<slug>/S/g' "$FX/list-sub" > "$FX/run-sub"
# Scenario：subagent 檔比 session 檔多時 session 檔仍在候選裡
CLAUDE_CONFIG_DIR="$CFG" zsh -f "$FX/run-session" > "$FX/out-session" 2>&1
grep -qF "$P/one.jsonl" "$FX/out-session" || fail "session 清單要含 session 檔：$(cat "$FX/out-session")"
# subagent 檔照修改時間整體排序，不分批（D89）：分在兩個 session 底下，前十個是最新的十個、新到舊
grep -qF -- '-exec ls -t {} +' "$FX/list-sub" && fail "subagent 那行不能用 -exec ls -t {} +，分批時各批自己排"
mkdir -p "$P/s2/subagents"
for i in 12 13 14; do touch -t 2026010201$i "$P/s2/subagents/d$i.jsonl"; done
CLAUDE_CONFIG_DIR="$CFG" zsh -f "$FX/run-sub" > "$FX/out-sub-all" 2>&1
want="$(printf '%s\n' "$P/s2/subagents/d14.jsonl" "$P/s2/subagents/d13.jsonl" "$P/s2/subagents/d12.jsonl" "$P/other/subagents/c11.jsonl" "$P/other/subagents/c10.jsonl" "$P/other/subagents/c9.jsonl" "$P/other/subagents/c8.jsonl" "$P/other/subagents/c7.jsonl" "$P/other/subagents/c6.jsonl" "$P/other/subagents/c5.jsonl")"
assert_eq "$(cat "$FX/out-sub-all")" "$want" "subagent 清單前十個是最新的十個、新到舊"
rm -rf "$P/s2"
# Scenario：沒有 subagents 資料夾時 zsh 不報錯（bash 也一樣）
rm -rf "$P/other"
for sh in "zsh -f" bash; do
  rc=0; CLAUDE_CONFIG_DIR="$CFG" $sh "$FX/run-sub" > "$FX/out-sub" 2> "$FX/err-sub" || rc=$?
  [ "$rc" = 0 ] || fail "$sh 跑 subagent 那行要退出 0，得到 $rc"
  grep -qF 'no matches found' "$FX/err-sub" && fail "$sh 跑 subagent 那行不能報 no matches found"
  [ -s "$FX/out-sub" ] && fail "$sh 沒有 subagent 檔時不能印東西：$(cat "$FX/out-sub")"
done
# Scenario：Paths 表寫 session id 檔名；不再用最新檔當目前 session
grep -qF '$CLAUDE_CODE_SESSION_ID.jsonl' "$H" || fail "Paths 表 transcript 那列要寫 \$CLAUDE_CODE_SESSION_ID.jsonl"
grep -qF 'The newest `.jsonl` directly in that folder is the current session' "$H" && fail "Paths 表不能再說最新的 .jsonl 是目前 session"

echo "ok: reflect transcript source"
