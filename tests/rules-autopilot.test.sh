#!/usr/bin/env bash
# rules-autopilot：rule_autopilot 寫明 worktree 的 openspec 路徑與測試指令寫法，測試指令依 repo 有沒有 tests/run.sh 決定。
# 驗收：openspec/changes/me-20261111-1326/specs/opsx-autonomy/spec.md「agent 規則寫明 worktree 的 openspec 路徑」
#       openspec/changes/agent-20261116-1405/specs/opsx-autonomy/spec.md「agent 規則規定測試指令的寫法」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$OPSX_ROOT/bin/lib/rules.sh"
has() { case "$1" in *"$2"*) ;; *) fail "rule_autopilot 缺 [$2]" ;; esac; }
gone() { case "$1" in *"$2"*) fail "rule_autopilot 不該有 [$2]" ;; esac; }

r="$(rule_autopilot "$OPSX_ROOT")"
# Scenario：autopilot 規則提到主 checkout
has "$r" '主 checkout'
has "$r" 'openspec/changes/<slug>/'
has "$r" 'worktree 裡沒有 `openspec/`'
# cd 會留到後面每個 Bash 呼叫：跑完 openspec 要回 worktree 根，否則測試、opsx、router 都在主 checkout 上看 cwd
has "$r" 'cd <主 checkout 絕對路徑> && openspec'
has "$r" 'cd <worktree 根>'
# Scenario：有 tests/run.sh 的 repo 注入 bash tests/run.sh
has "$r" 'bash tests/run.sh'
has "$r" '不加 `VAR=…` 或 `export`'
gone "$r" 'OPSX_ROOT='
# 每個 repo 有建議的 decision 交協調者 session 判斷後作答，approval 與沒有建議的由使用者答；操作類題不開 gate
# （coordinate-answer-all-repos D1、D2、D7，me-20261112-1415 D4）
has "$r" '有建議的 decision 交協調者 session 查規格、對照原則判斷後作答，你寫的建議只是參考'
gone "$r" '由協調者照建議答'
has "$r" 'approval 與沒有建議的題由使用者答'
has "$r" '每個 repo'
for k in '部署' 'CI' 'secrets' '花錢' '對外' '合併'; do has "$r" "$k"; done
# D12：例外清單跟 gaterule 的 hands 規則一致，要人動手的題也由使用者答
has "$r" '合併、要人動手的題除外'
gone "$r" '協調者不代答'
gone "$r" 'opsx-workflow 的 decision 由協調者照建議答'
has "$r" '不開 gate'
# 沙盒擋掉、跑一次就解掉的 needs: run 題標 by: coordinator；ring3、要人看、裝依賴的不標（coordinator-run-owned）
has "$r" 'by: coordinator'
has "$r" '跑一次'
has "$r" 'push'
# ring3 也標 by: coordinator，建議不帶連線字串，由 coordinate 自動跑（db-tests-auto-run coordinator-run spec）
has "$r" 'ring3'
has "$r" '--project ring3'
gone "$r" '要帶 env 重開 pane 的（ring3）'
RING3="$(printf '%s' "$r" | tr '；' '\n' | grep -F 'ring3')"
case "$RING3" in *TEST_DATABASE_URL=*) fail "提到 ring3 的那句不該帶 TEST_DATABASE_URL=：$RING3" ;; esac
# 白名單形狀由 coordinate 跑，其他照舊由協調者 session 跑（coordinate-runs-mechanical-gates）
has "$r" '建議是 pnpm vitest run <檔…>、pnpm exec vitest run <檔…>、pnpm exec tsc --noEmit [-p <路徑>]、pnpm typecheck:budget 的由 coordinate 自己跑、照實貼回，其他由協調者 session 跑'
BY="$(printf '%s' "$r" | tr '；' '\n' | grep -F 'by: coordinator')"
case "$BY" in *代答*) fail "寫 by: coordinator 的那句不該說代答：$BY" ;; esac
# 開 decision gate 前先讀已定規則，規則推不出照舊開 gate；approval gate 是授權，規則不代給（board-column-owners settled-rules-list、D19）
has "$r" '開 decision gate 前先讀主 checkout 的 openspec/rules.md'
has "$r" '規則推不出答案照舊開 gate'
has "$r" 'approval gate 照舊開'
# 第三級與合併類的題不經規則，一律交使用者（D38）
has "$r" '部署／CI／secrets、花錢或對外、合併的題不經規則，照舊開 gate'
gone "$r" '；開 gate 前先讀'
# 段與段用 ' · ' 隔開，AGENTS.md 依它拆條列：「Bash 會被 dontAsk 拒的寫法」要是自己的一段
has "$r" ' · Bash 會被 dontAsk 拒的寫法'
gone "$r" ' ·Bash'
# 新增的是 ' · ' 段，不是另一行
case "$r" in *$'\n'*) fail "rule_autopilot 要維持單行" ;; esac
# status-router-check：dontAsk 那段補會被拒的寫法，原本的照舊在（Scenario Outline，正例）
for w in '`>`／`>>` 重導向寫檔' '`;` 串接' '`rm`' 'heredoc 追加寫檔' '`VAR=… 指令` 前綴賦值' 'for / while（不寫迴圈）'; do
  has "$r" "$w"
done
grep -q '這串是手寫的' "$OPSX_ROOT/bin/lib/rules.sh" || fail "rules.sh 頂端要寫明 dontAsk 清單是手寫的"

# Scenario：沒有 tests/run.sh 的 repo 不注入 bash tests/run.sh
N="$(mk_repo NoRunner)"
n="$(rule_autopilot "$N")"
gone "$n" 'bash tests/run.sh'
has "$n" 'CLAUDE.md'
has "$n" 'package.json / pyproject'
has "$n" 'pnpm test'
has "$n" 'pytest'
has "$n" '主 checkout'
case "$n" in *$'\n'*) fail "rule_autopilot 要維持單行" ;; esac
# test-run-rule-edges Scenario Outline：否分支列出前綴規則與清單外做法（一般 4 列、邊界 1 列）
has "$n" '不加 `VAR=…` 或 `export`'
has "$n" '`TEST_DATABASE_URL=`'
# 整句比對：dontAsk 通則也有 needs: run gate、不換寫法重試，拆開比對分不出是哪一段說的
has "$n" '清單外的測試指令被 dontAsk 拒就開 needs: run gate，不換寫法重試'
has "$n" 'pnpm vitest'
case "$n" in *'TEST_DATABASE_URL='*'pnpm test / pnpm vitest 除外'*) ;; *) fail "TEST_DATABASE_URL 例外要點名 pnpm test 與 pnpm vitest: $n" ;; esac
# test-run-rule-edges Scenario：有 run.sh 分支寫明只認檔名；否分支不提
U="$(mk_repo UnrelatedRunner)"
mkdir -p "$U/tests"; printf '#!/usr/bin/env bash\nmake test\n' > "$U/tests/run.sh"
u="$(rule_autopilot "$U")"
has "$u" 'bash tests/run.sh'
has "$u" '只認 `tests/run.sh` 這個檔名'
gone "$n" '只認 `tests/run.sh` 這個檔名'
# 反例：有 tests/run.sh 時不出現否分支的字句（「不換寫法重試」dontAsk 通則也會用，改看否分支獨有的那句）
gone "$r" 'TEST_DATABASE_URL='
gone "$r" '清單外的測試指令被 dontAsk 拒'
# Scenario Outline 邊界：沒有 package.json 的 repo 不提醒 pnpm docs:api
gone "$n" 'pnpm docs:api'
gone "$r" 'pnpm docs:api'

# Scenario：package.json 有 docs:api script 時提醒單獨下（me-20261116-1650-2）
D="$(mk_repo DocsApi)"
printf '{"scripts":{"build":"tsc","docs:api":"tsx scripts/api-docs/gen.ts"}}\n' > "$D/package.json"
d="$(rule_autopilot "$D")"
has "$d" ' · `pnpm docs:api` 要單獨下'
# openspec 規則會 cd 到主 checkout；沒先回 worktree 根，沙箱外的產生器就寫進主 checkout 的 docs/api/
has "$d" '先單獨 cd 到 worktree 根'
# 提醒看 worktree 的 package.json、allow 看主 checkout 的，兩邊對不上時 dontAsk 會拒
has "$d" '被 dontAsk 拒就開 needs: run gate，不換寫法重試'
has "$d" '不接 `cd … &&`'
has "$d" '不接 pipe'
gone "$d" ' ·  · '
case "$d" in *' · ') fail "rule_autopilot 不該以分隔符結尾" ;; esac
case "$d" in *$'\n'*) fail "rule_autopilot 要維持單行" ;; esac
# Scenario Outline 一般：package.json 只有 build 與 test 不提醒
B="$(mk_repo BuildTestOnly)"
printf '{"scripts":{"build":"tsc","test":"vitest"}}\n' > "$B/package.json"
gone "$(rule_autopilot "$B")" 'pnpm docs:api'

# open-tasks-hidden-by-mr D9：禁用寫法點名四種會出錯的改檔寫法（Scenario Outline），原本的照舊在
for w in '`perl -pi`' '`sed -i`' '`git for-each-ref --format=%(…)`' '沒加引號的 glob'; do has "$r" "$w"; done
for w in 'heredoc 追加寫檔' '`VAR=… 指令` 前綴賦值'; do has "$r" "$w"; done
# D9：記錄寫法是完整指令，照字面跑會被 opsx log 接受；不再把「依使用者既定規則」寫得像 tag
has "$r" '`opsx log <slug> <你的名字> 自動採用 "…"`'
has "$r" '`opsx log <slug> <你的名字> 已決定 "依使用者既定規則：…"`'
gone "$r" '記「依使用者既定規則」'
gone "$r" '記「自動採用」'
L="$(mk_repo LogRule)"; mk_change "$L" card
( cd "$L" && opsx log card claude 自動採用 "採 Recommended" ) > /dev/null || fail "自動採用的寫法要被 opsx log 接受"
( cd "$L" && opsx log card claude 已決定 "依使用者既定規則：一張卡" ) > /dev/null || fail "依使用者既定規則的寫法要被 opsx log 接受"

# router-log-tag-mismatch D1：dontAsk 那段有通則「開頭不在允許清單的指令會被拒」，例子與撞到時的做法都在同一段
for root in "$OPSX_ROOT" "$N"; do
  DA="$(rule_autopilot "$root" | awk -F' · ' '{ for (i = 1; i <= NF; i++) if ($i ~ /^Bash 會被 dontAsk 拒的寫法/) print $i }')"
  [ -n "$DA" ] || fail "找不到「Bash 會被 dontAsk 拒的寫法」那段（${root}）"
  # Scenario Outline：一般兩列、邊界一列（單段的 bash -c 也會被拒）
  for w in '`git archive`' '`perl`' '`bash -c`'; do has "$DA" "$w"; done
  # Claude Code 與 opsx 閘門都先剝掉 time，time 前綴不會因為 time 被拒
  gone "$DA" '`time` 前綴'
  # 順序釘住「主張、先改用、做不到才開 gate」，寫成否定句或拿掉先改用都會紅
  case "$DA" in *'開頭不在允許清單的指令會被拒'*'清單裡的工具做得到就改用'*'做不到才開 needs: run gate，不換寫法重試'*) ;; *) fail "dontAsk 通則的主張與做法順序不對（${root}）: $DA" ;; esac
  for w in '改檔用 Edit' '`git show <rev>:<path>`' '不包一層 `bash -c` 或換 shell 繞過'; do has "$DA" "$w"; done
  # 第二級動作的 deny 訊息帶 action:，要開 approval gate（hooks/opsx-grant-gate.sh）
  has "$DA" 'deny 訊息寫了 `action:` 的照 approval gate 寫'
  # 反例：原本的寫法照舊在
  for w in 'bash -c 跑多段' '`;` 串接' 'for / while（不寫迴圈）'; do has "$DA" "$w"; done
done

# Scenario：沒給 repo 根目錄就失敗
assert_rc 1 rule_autopilot
rule_autopilot 2>&1 | grep -q 'repo 根目錄' || fail "沒給參數的錯誤訊息要說缺 repo 根目錄"
echo ok
