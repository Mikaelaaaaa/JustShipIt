#!/usr/bin/env bash
# stage_of / stage_name 與它們的 helper 的逐字比對。grill 與 propose 兩站的列照 openspec/changes/me-20261116-1046 的規則，其他列是 dc086e8 跑出來的輸出。
# 驗收：openspec/changes/collect-background/subs/stage-fewer-forks/specs/board-collect/spec.md「stage 判斷結果不因效能改動而變」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

bash_fn() { ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; "$@" ); }
R="$(mk_repo stage)"
C="$R/openspec/changes"
card() { # card <slug> [kind]：kind 空就不寫 kind 行
  mkdir -p "$C/$1"
  if [ -n "${2:-}" ]; then printf 'schema: opsx\nkind: %s\n' "$2" > "$C/$1/.openspec.yaml"; else printf 'schema: opsx\n' > "$C/$1/.openspec.yaml"; fi
}
pending() { printf '## 已知\n- x\n\n## 待決\n- 要不要 A？\n\n## 不做\n' > "$C/$1/explore.md"; }
nopending() { printf '## 已知\n- x\n\n## 待決\n<!-- 無 -->\n- \n（沒有）\n\n## 不做\n- y\n' > "$C/$1/explore.md"; }
tasks_open() { printf '## 1\n- [x] 1.1 a\n- [ ] 1.2 b\n' > "$C/$1/tasks.md"; }
tasks_done() { printf '## 1\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n  - [x] 1.2 b\n    - 測試：無 · fixture\n' > "$C/$1/tasks.md"; }
tests_is() { printf '{"phase":"apply","step":2,"total":2,"tests":"%s"}\n' "$2" > "$C/$1/status.json"; }

# 每種站點一張
mkdir -p "$C/only-inbox"; printf -- '---\nsource: me\n---\n想做 X\n' > "$C/only-inbox/inbox.md"
card ex-empty perf
card grill-dev dev; pending grill-dev
card grill-ops ops; pending grill-ops
card grill-empty dev; nopending grill-empty
card grill-empty-perf perf; nopending grill-empty-perf
card prop-chore-empty chore; nopending prop-chore-empty
card prop-chore chore; pending prop-chore
card prop-bugfix bug-fix; pending prop-bugfix
card grill-left dev; printf '## 已知\n- x\n\n## 待決\n- 要不要 B？\n  - waits on gate: g1\n\n## 不做\n' > "$C/grill-left/explore.md"; printf '# grill\n' > "$C/grill-left/grill.md"
card prop-answered-left dev; pending prop-answered-left; printf '# grill\n' > "$C/prop-answered-left/grill.md"
card prop-tomb dev; printf '## 已知\n- x\n\n## 待決\n- （原待決 1：grill D1 已定）\n\n## 不做\n' > "$C/prop-tomb/explore.md"; printf '# grill\n' > "$C/prop-tomb/grill.md"
card grill-legacy-pending dev; pending grill-legacy-pending; printf '# proposal\n' > "$C/grill-legacy-pending/proposal.md"
card prop-grilled dev; nopending prop-grilled; printf '# grill\n' > "$C/prop-grilled/grill.md"
card prop-legacy dev; nopending prop-legacy; printf '# proposal\n' > "$C/prop-legacy/proposal.md"
card prop-chore-grilled chore; pending prop-chore-grilled; printf '# grill\n' > "$C/prop-chore-grilled/grill.md"
card apply-open dev; tasks_open apply-open
card apply-red refactoring; tasks_done apply-red; tests_is apply-red red
card apply-nostatus dev; tasks_done apply-nostatus
card review-green perf; tasks_done review-green; tests_is review-green green; green_records "$R" review-green
card pr-ready dev; tasks_done pr-ready; printf '# report\n沒有 MR\n' > "$C/pr-ready/report.md"
card pr-notasks dev; printf '# report\n' > "$C/pr-notasks/report.md"
card apply-back dev; tasks_open apply-back; printf '# report\n' > "$C/apply-back/report.md"
card babysit-gl dev; tasks_open babysit-gl; printf '# report\n\n## MR\nMR: https://gitlab.example.com/g/p/-/merge_requests/42 (draft)\n' > "$C/babysit-gl/report.md"
card babysit-gh chore; printf '## MR\nsee (https://github.com/o/r/pull/7) and https://github.com/o/r/pull/8\nhttps://github.com/o/r/pull/9\n' > "$C/babysit-gh/report.md"
# 有 MR 的卡照邏輯表、沒勾的 task、審過：決定下一站。驗收：openspec/changes/map-once-at-mr/specs/user-review-stage/spec.md「開了 MR 的卡接哪一站」
git -C "$R" branch feat/mr-mapgone-ok/mikaela; git -C "$R" branch feat/mr-approved/mikaela; git -C "$R" branch feat/mr-approved-nomsg/mikaela; git -C "$R" branch feat/mr-approved-open/mikaela; git -C "$R" branch feat/in-workplan/mikaela
git -C "$R" branch feat/mr-stale/mikaela; git -C "$R" branch feat/mr-elsewhere/mikaela
ON="$(git -C "$R" rev-parse HEAD)"
git -C "$R" commit -q --allow-empty -m "只在別的分支上"; git -C "$R" branch feat/else/mikaela
OFF="$(git -C "$R" rev-parse HEAD)"
mr_report() { # mr_report <slug> <邏輯表那一行，空的就沒有這一段> <審過：的 sha，空的就沒有這一行> [沒有訊息就給 nomsg]
  { printf '# report\n\n## MR\nhttps://gitlab.example.com/g/p/-/merge_requests/42\n'
    [ -z "$3" ] || printf '審過：%s 2026-12-16T12:00:00+08:00\n' "$3"
    [ -z "$2" ] || printf '\n## 邏輯表\n%s\n' "$2"
    [ -n "${4:-}" ] || printf "\n## 給使用者審\n看這支\n"; } > "$C/$1/report.md"
  case "$2" in openspec/*) printf '# map\n' > "$C/$1/logic-map.md" ;; esac
}
mapline() { printf 'openspec/changes/%s/logic-map.md · abc1234' "$1"; }
card mr-wait dev; mr_report mr-wait "$(mapline mr-wait)" ""
card mr-nomsg dev; mr_report mr-nomsg "$(mapline mr-nomsg)" "" nomsg
card mr-approved-nomsg dev; mr_report mr-approved-nomsg "$(mapline mr-approved-nomsg)" "$ON" nomsg
card mr-approved dev; mr_report mr-approved "$(mapline mr-approved)" "$ON"
card mr-approved-open dev; tasks_open mr-approved-open; mr_report mr-approved-open "$(mapline mr-approved-open)" "${ON:0:7}"
card mr-open dev; tasks_open mr-open; mr_report mr-open "$(mapline mr-open)" ""
card mr-nomap dev; mr_report mr-nomap "" ""
card mr-nomap-open dev; tasks_open mr-nomap-open; mr_report mr-nomap-open "" "" nomsg
card mr-mapgone dev; mr_report mr-mapgone "$(mapline mr-mapgone)" ""; rm "$C/mr-mapgone/logic-map.md"
card mr-mapgone-ok dev; mr_report mr-mapgone-ok "$(mapline mr-mapgone-ok)" "$ON"; rm "$C/mr-mapgone-ok/logic-map.md"
card mr-mapfail dev; mr_report mr-mapfail "產表失敗：fetch 失敗" ""
# 規格 Examples 的三列：有表＋1 未勾＋訊息還沒寫、產表失敗＋訊息還沒寫、沒有表＋0 未勾＋訊息還沒寫
card mr-open-nomsg dev; tasks_open mr-open-nomsg; mr_report mr-open-nomsg "$(mapline mr-open-nomsg)" "" nomsg
card mr-mapfail-nomsg dev; mr_report mr-mapfail-nomsg "產表失敗：fetch 失敗" "" nomsg
card mr-nomap-nomsg dev; mr_report mr-nomap-nomsg "" "" nomsg
card mr-mapskip dev; mr_report mr-mapskip "skip：使用者放行（logic-map-failed-1）" ""
card mr-stale dev; mr_report mr-stale "$(mapline mr-stale)" "$OFF"
card mr-gone-sha dev; mr_report mr-gone-sha "$(mapline mr-gone-sha)" 9999999
card mr-othermap dev; mr_report mr-othermap "$(mapline other)" ""
# 卡名對不到分支名時照 workplan 的 branch 認
card wp-approved dev; mr_report wp-approved "$(mapline wp-approved)" "$ON"
# 別段的「審過：」不算
card mr-elsewhere dev; mr_report mr-elsewhere "$(mapline mr-elsewhere)" ""; printf '\n## Notes\n審過：%s x\n' "$ON" >> "$C/mr-elsewhere/report.md"
card archive-pr dev; tasks_open archive-pr
card archive-child dev
card notmerged dev; tasks_open notmerged
card split-list dev; printf -- '---\nsource: me\nsplit_into: [a, b] # 拆好了\n---\n' > "$C/split-list/inbox.md"; tasks_open split-list
card split-plain ops; printf -- '---\nsplit_into: a b  \n---\n' > "$C/split-plain/inbox.md"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: f
    prs:
      - name: archive-pr
        branch: feat/archive-pr/mikaela
        status: merged   # 已合
        depends-on: []
        changes:
          - name: archive-child
            status: done
      - name: notmerged
        branch: feat/notmerged/mikaela
        status: in-progress
        changes:
          - name: x
      - name: wp-approved
        branch: feat/in-workplan/mikaela
        status: in-progress
EOF

# kind 讀不到時用 dev；kind 照原樣（含尾端空白、第一個 kind 行、CRLF 的 \r）
mkdir -p "$C/no-yaml"
card no-kind
card kind-trailing; printf 'schema: opsx\nkind:   perf  \nkind: dev\n' > "$C/kind-trailing/.openspec.yaml"
card kind-noeol; printf 'schema: opsx\nkind: chore' > "$C/kind-noeol/.openspec.yaml"
card kind-indented; printf 'schema: opsx\n  kind: chore\n' > "$C/kind-indented/.openspec.yaml"
card kind-crlf; printf 'schema: opsx\r\nkind: ops\r\n' > "$C/kind-crlf/.openspec.yaml"

# split_into 為空的各種寫法不算已拆；frontmatter 外、沒有 frontmatter 的 split_into 不算
n=0
for v in '[]' '[ ]' '""' "''" '~' 'null' '' '[] # 沒拆'; do
  n=$((n+1)); card "split-empty-$n" dev; tasks_open "split-empty-$n"
  printf -- '---\nsplit_into: %s\n---\n' "$v" > "$C/split-empty-$n/inbox.md"
done
card split-after-fm dev; printf -- '---\nsource: me\n---\nsplit_into: [a]\n' > "$C/split-after-fm/inbox.md"
card split-no-fm dev; printf -- 'split_into: [a]\n---\n' > "$C/split-no-fm/inbox.md"
card split-crlf dev; printf -- '---\r\nsource: me\r\nsplit_into: [a, b]\r\n---\r\n' > "$C/split-crlf/inbox.md"
card split-crlf-empty dev; tasks_open split-crlf-empty; printf -- '---\r\nsplit_into: []\r\n---\r\n' > "$C/split-crlf-empty/inbox.md"
card split-noeol dev; printf -- '---\nsplit_into: [z]' > "$C/split-noeol/inbox.md"
card split-hash dev; printf -- '---\nsplit_into: a#b # c # d\n---\n' > "$C/split-hash/inbox.md"
card split-onlyhash dev; printf -- '---\nsplit_into: # 沒填\n---\n' > "$C/split-onlyhash/inbox.md"
card split-twice dev; printf -- '---\nsplit_into: []\nsplit_into: [b]\n---\n' > "$C/split-twice/inbox.md"
# split_off 是原卡留作主 change 時記拆出去的新主卡：不算已拆，照一般規則；同時有 split_into 的舊卡照舊停在 split
card split-off-only dev; nopending split-off-only; printf '# grill\n' > "$C/split-off-only/grill.md"; printf -- '---\nsplit_off: [a, b]\n---\n' > "$C/split-off-only/inbox.md"
card split-off-both dev; printf -- '---\nsplit_into: [a]\nsplit_off: [b]\n---\n' > "$C/split-off-both/inbox.md"

# 期望值：dc086e8 的 stage_of 輸出。stage_name 是第一個欄位
n=0
while IFS='|' read -r slug want; do
  n=$((n+1))
  assert_eq "$(bash_fn stage_of "$R" "$slug")" "$want" "stage_of [$slug]"
  assert_eq "$(bash_fn stage_name "$R" "$slug")" "${want%% *}" "stage_name [$slug]"
done <<'TABLE'
|explore · （沒有對到卡，先建殼）· — · skills/explore/SKILL.md
nope|explore · （沒有對到卡，先建殼）· — · skills/explore/SKILL.md
only-inbox|explore · only-inbox · dev · skills/explore/SKILL.md
ex-empty|explore · ex-empty · perf · skills/explore/SKILL.md
grill-dev|grill · grill-dev · dev · skills/grill/SKILL.md
grill-ops|grill · grill-ops · ops · skills/grill/SKILL.md
grill-empty|grill · grill-empty · dev · skills/grill/SKILL.md
grill-empty-perf|grill · grill-empty-perf · perf · skills/grill/SKILL.md
prop-chore-empty|propose · prop-chore-empty · chore · skills/propose/SKILL.md
prop-chore|propose · prop-chore · chore · skills/propose/SKILL.md
prop-bugfix|propose · prop-bugfix · bug-fix · skills/propose/SKILL.md
grill-left|grill · grill-left · dev · skills/grill/SKILL.md
prop-answered-left|propose · prop-answered-left · dev · skills/propose/SKILL.md
prop-tomb|propose · prop-tomb · dev · skills/propose/SKILL.md
grill-legacy-pending|grill · grill-legacy-pending · dev · skills/grill/SKILL.md
prop-grilled|propose · prop-grilled · dev · skills/propose/SKILL.md
prop-legacy|propose · prop-legacy · dev · skills/propose/SKILL.md
prop-chore-grilled|propose · prop-chore-grilled · chore · skills/propose/SKILL.md
apply-open|apply · apply-open · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
apply-red|apply · apply-red · refactoring · skills/apply/SKILL.md · skills/apply/references/playbooks/refactoring.md · skills/tdd/SKILL.md（tasks 全勾但測試紀錄不是全綠：tests/a.test.sh missing（沒有跑在目前內容上的紀錄）。前景跑這些檔、不接 pipe，hook 才記得到）
apply-nostatus|apply · apply-nostatus · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（tasks 全勾但測試紀錄不是全綠：tests/a.test.sh missing（沒有跑在目前內容上的紀錄）。前景跑這些檔、不接 pipe，hook 才記得到）
review-green|review · review-green · perf · skills/review/SKILL.md · skills/review/references/ponytail-review.md
pr-ready|pr · pr-ready · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md
pr-notasks|pr · pr-notasks · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md
apply-back|apply · apply-back · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（review 退回了 task，先做完）
babysit-gl|apply · babysit-gl · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（MR 已開，先把 task 做完）
babysit-gh|pr · babysit-gh · chore · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
mr-wait|wait · mr-wait · dev · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve mr-wait --sha <審的版本>，這一站不做事
mr-nomsg|pr · mr-nomsg · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，給使用者審的訊息還沒寫）
mr-approved-nomsg|babysit · mr-approved-nomsg · dev · skills/babysit/SKILL.md（使用者審過了，做到可以合併）
mr-approved|babysit · mr-approved · dev · skills/babysit/SKILL.md（使用者審過了，做到可以合併）
mr-approved-open|apply · mr-approved-open · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（MR 已開，先把 task 做完）
mr-open|apply · mr-open · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（MR 已開，先把 task 做完）
mr-nomap|pr · mr-nomap · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
mr-nomap-open|apply · mr-nomap-open · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（MR 已開，先把 task 做完）
mr-mapgone|pr · mr-mapgone · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，logic-map.md 不見了，要重產）
mr-mapgone-ok|babysit · mr-mapgone-ok · dev · skills/babysit/SKILL.md（使用者審過了，做到可以合併）
mr-mapfail|pr · mr-mapfail · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
mr-open-nomsg|apply · mr-open-nomsg · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md（MR 已開，先把 task 做完）
mr-mapfail-nomsg|pr · mr-mapfail-nomsg · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
mr-nomap-nomsg|pr · mr-nomap-nomsg · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
mr-mapskip|wait · mr-mapskip · dev · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve mr-mapskip --sha <審的版本>，這一站不做事
mr-stale|wait · mr-stale · dev · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve mr-stale --sha <審的版本>，這一站不做事
mr-gone-sha|wait · mr-gone-sha · dev · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve mr-gone-sha --sha <審的版本>，這一站不做事
mr-othermap|pr · mr-othermap · dev · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）
wp-approved|babysit · wp-approved · dev · skills/babysit/SKILL.md（使用者審過了，做到可以合併）
mr-elsewhere|wait · mr-elsewhere · dev · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve mr-elsewhere --sha <審的版本>，這一站不做事
archive-pr|archive · archive-pr · dev · skills/archive/SKILL.md
archive-child|archive · archive-child · dev · skills/archive/SKILL.md
notmerged|apply · notmerged · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-list|split · split-list · dev · 已拆成 [a, b]，這張不再往下做
split-plain|split · split-plain · ops · 已拆成 a b  ，這張不再往下做
no-yaml|explore · no-yaml · dev · skills/explore/SKILL.md
no-kind|explore · no-kind · dev · skills/explore/SKILL.md
kind-trailing|explore · kind-trailing · perf   · skills/explore/SKILL.md
kind-noeol|explore · kind-noeol · chore · skills/explore/SKILL.md
kind-indented|explore · kind-indented · dev · skills/explore/SKILL.md
split-empty-1|apply · split-empty-1 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-2|apply · split-empty-2 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-3|apply · split-empty-3 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-4|apply · split-empty-4 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-5|apply · split-empty-5 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-6|apply · split-empty-6 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-7|apply · split-empty-7 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-empty-8|apply · split-empty-8 · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-after-fm|explore · split-after-fm · dev · skills/explore/SKILL.md
split-no-fm|explore · split-no-fm · dev · skills/explore/SKILL.md
split-crlf|split · split-crlf · dev · 已拆成 [a, b]，這張不再往下做
split-crlf-empty|apply · split-crlf-empty · dev · skills/apply/SKILL.md · skills/apply/references/playbooks/dev.md · skills/tdd/SKILL.md
split-noeol|split · split-noeol · dev · 已拆成 [z]，這張不再往下做
split-hash|split · split-hash · dev · 已拆成 a#b，這張不再往下做
split-onlyhash|explore · split-onlyhash · dev · skills/explore/SKILL.md
split-twice|explore · split-twice · dev · skills/explore/SKILL.md
split-off-only|propose · split-off-only · dev · skills/propose/SKILL.md
split-off-both|split · split-off-both · dev · 已拆成 [a]，這張不再往下做
TABLE
# kind 欄位帶著 CRLF 的 \r，寫不進上面的表
assert_eq "$(bash_fn stage_of "$R" kind-crlf)" "$(printf 'explore · kind-crlf · ops\r · skills/explore/SKILL.md')" "stage_of [kind-crlf]"
assert_eq "$(bash_fn stage_name "$R" kind-crlf)" explore "stage_name [kind-crlf]"
# 表裡除了空 slug 和 nope 都是 fixture 卡，加上 kind-crlf 要等於 fixture 卡數：加卡忘了加期望值會在這裡抓到
assert_eq "$(( n - 1 ))" "$(ls "$C" | wc -l | tr -d ' ')" "表的卡數 + kind-crlf = fixture 卡數"

assert_rc 1 bash_fn st_sendable_stage "$R" mr-wait wait

# helper 的原始輸出（含結尾換行與否），dispatch、hooks、merge、mr 直接用它們
assert_bytes() { # assert_bytes <printf 格式的期望值> <cmd…>
  local want="$1"; shift
  printf "$want" > "$FX/want"; bash_fn "$@" > "$FX/got"
  cmp -s "$FX/want" "$FX/got" || fail "$* bytes: want [$(od -c "$FX/want")] got [$(od -c "$FX/got")]"
}
assert_bytes 'perf  \n' st_card_kind "$C/kind-trailing"
assert_bytes 'chore' st_card_kind "$C/kind-noeol"
assert_bytes 'ops\r\n' st_card_kind "$C/kind-crlf"
assert_bytes '' st_card_kind "$C/no-kind"
assert_bytes '' st_card_kind "$C/no-yaml"
assert_bytes 'https://gitlab.example.com/g/p/-/merge_requests/42\n' st_mr_url "$C/babysit-gl"
assert_bytes 'https://github.com/o/r/pull/7\n' st_mr_url "$C/babysit-gh"
assert_bytes '' st_mr_url "$C/pr-ready"
assert_bytes '' st_mr_url "$C/no-yaml"
M="$FX/mr"; mkdir -p "$M"
printf '## MR\nx https://h/merge_requests/1/pull/2 y\n' > "$M/report.md"
assert_bytes 'https://h/merge_requests/1/pull/2\n' st_mr_url "$M"
printf '## MR\r\nno\r\nhttp://a.b/c/pull/33\r\n' > "$M/report.md"
assert_bytes 'http://a.b/c/pull/33\n' st_mr_url "$M"
printf '## MR\nhttps://a/pull/x\nhttps://b/pull/4' > "$M/report.md"
assert_bytes 'https://b/pull/4\n' st_mr_url "$M"
# 標題行尾端有空白或 tab 照樣認得
printf '# r\n\n## MR \t\nhttps://g/a/-/merge_requests/8\n' > "$M/report.md"
assert_bytes 'https://g/a/-/merge_requests/8\n' st_mr_url "$M"
printf '# r\n\n## MRX\nhttps://g/a/-/merge_requests/9\n' > "$M/report.md"
assert_bytes '' st_mr_url "$M"
# 只取 ## MR 段的第一個 MR 網址（Scenario Outline）
printf '# r\n\n## MR\nhttps://g/a/-/merge_requests/7\n' > "$M/report.md"
assert_bytes 'https://g/a/-/merge_requests/7\n' st_mr_url "$M"
printf '# r\n\n## Consider\n- 見 https://g/a/-/merge_requests/3\n\n## MR\nhttps://g/a/-/merge_requests/7\n' > "$M/report.md"
assert_bytes 'https://g/a/-/merge_requests/7\n' st_mr_url "$M"
printf '# r\n\n## Consider\n- 見 https://g/a/-/merge_requests/3\n' > "$M/report.md"
assert_bytes '' st_mr_url "$M"
printf '# r\n\n## MR\n還沒開\n\n## Notes\nhttps://github.com/o/r/pull/9\n' > "$M/report.md"
assert_bytes '' st_mr_url "$M"
# bin/opsx 是 set -e：helper 直接呼叫（不在 $() 或條件裡）也不能讓呼叫端結束
for f in st_mr_url st_card_kind st_split_into; do
  assert_eq "$(set -e; source "$OPSX_ROOT/bin/lib/stage.sh"; "$f" "$C/babysit-gl" >/dev/null; "$f" "$C/no-yaml" >/dev/null; echo after)" after "$f 在 set -e 下"
done
assert_bytes '[a, b]\n' st_split_into "$C/split-list"
assert_bytes '[a, b]\n' st_split_into "$C/split-crlf"
assert_bytes '[z]\n' st_split_into "$C/split-noeol"
assert_bytes '' st_split_into "$C/split-empty-8"
assert_bytes '' st_split_into "$C/no-yaml"
assert_bytes 'feat/archive-pr/mikaela\n' wp_pr_field "$R" archive-child branch
assert_bytes 'merged\n' wp_pr_field "$R" archive-pr status
assert_bytes 'in-progress\n' wp_pr_field "$R" x status
assert_bytes '' wp_pr_field "$R" nope branch
# 序列不縮排（PyYAML `sort_keys=False` 的輸出，`name` 是每個項目的第一個 key；`prs:` 與 `- name:` 同縮排，`changes:` 亦同）
FLAT="$FX/flat"; mkdir -p "$FLAT/openspec"
cat > "$FLAT/openspec/workplan.yaml" <<'EOF'
features:
- name: f
  prs:
  - name: p1
    branch: feat/p1/u
    status: merged
    depends-on: []
    changes:
    - name: c1
      status: done
      depends-on: []
  - name: p2
    branch: feat/p2/u
    status: pending
    depends-on:
    - p1
    changes:
    - name: c2
      status: pending
      depends-on: []
EOF
assert_bytes 'feat/p1/u\n' wp_pr_field "$FLAT" p1 branch
assert_bytes 'merged\n' wp_pr_field "$FLAT" c1 status
assert_bytes 'feat/p2/u\n' wp_pr_field "$FLAT" p2 branch
assert_bytes 'pending\n' wp_pr_field "$FLAT" c2 status
assert_bytes 'feat/p1/u\n' wp_pr_field "$FLAT" c1 branch
assert_bytes '' wp_pr_field "$FLAT" nope branch
# change 底下有更深的 `- name:` 清單，後面還有 change 與 PR；空 `changes: []`；第二個 feature（兩種縮排）
DEEP="$FX/deep"; mkdir -p "$DEEP/openspec"
cat > "$DEEP/openspec/workplan.yaml" <<'EOF'
features:
  - name: f
    prs:
      - name: p1
        branch: b1
        status: merged
        changes:
          - name: c1
            status: done
            steps:
              - name: s
          - name: c2
            status: done
      - name: p2
        branch: b2
        status: pending
        changes: []
      - name: p3
        branch: b3
        status: done
  - name: g
    prs:
      - name: p4
        branch: b4
        status: pending
EOF
assert_bytes 'b1\n' wp_pr_field "$DEEP" c2 branch
assert_bytes 'merged\n' wp_pr_field "$DEEP" c2 status
assert_bytes 'b2\n' wp_pr_field "$DEEP" p2 branch
assert_bytes 'done\n' wp_pr_field "$DEEP" p3 status
assert_bytes 'b4\n' wp_pr_field "$DEEP" p4 branch
DEEPF="$FX/deepflat"; mkdir -p "$DEEPF/openspec"
cat > "$DEEPF/openspec/workplan.yaml" <<'EOF'
features:
- name: f
  prs:
  - name: p1
    branch: b1
    status: merged
    changes:
    - name: c1
      status: done
      steps:
      - name: s
    - name: c2
      status: done
  - name: p2
    branch: b2
    status: pending
    changes: []
  - name: p3
    branch: b3
    status: done
- name: g
  prs:
  - name: p4
    branch: b4
    status: pending
EOF
assert_bytes 'b1\n' wp_pr_field "$DEEPF" c2 branch
assert_bytes 'merged\n' wp_pr_field "$DEEPF" c2 status
assert_bytes 'b2\n' wp_pr_field "$DEEPF" p2 branch
assert_bytes 'done\n' wp_pr_field "$DEEPF" p3 status
assert_bytes 'b4\n' wp_pr_field "$DEEPF" p4 branch
# YAML 的 null 與 ~ 是空值，引號包住的 "null" 與 nullable 是字串；PR 底下的 `- name:` 清單（reviewers）不離開 PR 層；
# feature 層在 `prs:` 之後的清單（follow-ups）不是 PR（兩種縮排）
SIB="$FX/sib"; mkdir -p "$SIB/openspec"
cat > "$SIB/openspec/workplan.yaml" <<'EOF'
features:
  - name: f
    prs:
      - name: p1
        branch: null
        status: ~
      - name: p2
        branch: nullable
        status: pending
      - name: p3
        reviewers:
          - name: alice
        branch: b3
        status: merged
      - name: p5
        branch: "null"
    follow-ups:
      - name: fu1
        status: merged
        branch: bfu
  - name: g
    prs:
      - name: p4
        branch: b4
EOF
SIBF="$FX/sibflat"; mkdir -p "$SIBF/openspec"
cat > "$SIBF/openspec/workplan.yaml" <<'EOF'
features:
- name: f
  prs:
  - name: p1
    branch: null
    status: ~
  - name: p2
    branch: nullable
    status: pending
  - name: p3
    reviewers:
    - name: alice
    branch: b3
    status: merged
  - name: p5
    branch: "null"
  follow-ups:
  - name: fu1
    status: merged
    branch: bfu
- name: g
  prs:
  - name: p4
    branch: b4
EOF
for W in "$SIB" "$SIBF"; do
  assert_bytes '\n' wp_pr_field "$W" p1 branch
  assert_bytes '\n' wp_pr_field "$W" p1 status
  assert_bytes 'nullable\n' wp_pr_field "$W" p2 branch
  assert_bytes 'b3\n' wp_pr_field "$W" p3 branch
  assert_bytes 'merged\n' wp_pr_field "$W" p3 status
  assert_bytes 'null\n' wp_pr_field "$W" p5 branch
  assert_bytes '' wp_pr_field "$W" fu1 status
  assert_bytes '' wp_pr_field "$W" fu1 branch
  assert_bytes 'b4\n' wp_pr_field "$W" p4 branch
done

# blocks-from: apply 的 gate（dispatch 的 install-deps）：卡還沒有 tasks.md 時不算 open，也不擋 Stop；有 tasks.md 後照一般 gate 算
# 驗收：openspec/changes/me-20261116-1650-4/specs/opsx-dispatch/spec.md「install 失敗照樣派、開 needs: run gate」
DG="$FX/deps-card"; mkdir -p "$DG"
printf '## install-deps\ntype: decision\nstatus: open\nneeds: run\nblocks-from: apply\n問題: 裝依賴？\n' > "$DG/gates.md"
assert_bytes '0' st_open_gates "$DG"
assert_bytes '0' st_open_gates_blocking "$DG"
printf '\n## other\ntype: decision\nstatus: open\n問題: 選哪個？\n' >> "$DG/gates.md"
assert_bytes '1' st_open_gates "$DG"
assert_bytes '1' st_open_gates_blocking "$DG"
printf '## 1\n- [ ] 1.1 a\n' > "$DG/tasks.md"
assert_bytes '2' st_open_gates "$DG"
assert_bytes '2' st_open_gates_blocking "$DG"
# 只擋 apply 的那題答完了：有 tasks.md 也不算
printf '## install-deps\ntype: decision\nstatus: answered\nblocks-from: apply\n' > "$DG/gates.md"
assert_bytes '0' st_open_gates "$DG"
# gates.md 切在多位元組字中間：UTF-8 locale 下也照常計數、結束碼 0
DU="$FX/utf8-card"; mkdir -p "$DU"
printf '## g1\ntype: decision\nstatus: open\n問題: 選哪個\xe4\xbd' > "$DU/gates.md"
got="$(LC_ALL=en_US.UTF-8 bash_fn st_gates_file_count "$DU/gates.md" all)"; assert_eq "$?" 0 "切半的字不讓計數失敗"
assert_eq "$got" 1 "切半的字照常計 1 題"
# 完整的 gates.md 計數不變：問接站的那題不算 blocking
printf '## g1\ntype: decision\nstatus: open\n問題: 選哪個？\n\n## g2\ntype: decision\nstatus: open\n問題: 要不要接 /apply？\n' > "$DU/gates.md"
assert_eq "$(LC_ALL=en_US.UTF-8 bash_fn st_gates_file_count "$DU/gates.md" blocking)" 1 "問接站的那題不算"

# review 寫完 report.md 之後才答的決定題：要開 MR 的卡送 review 不送 pr；不算數的 gate 形狀與已開 MR 的卡不改下一站。report.md 修改時間固定在 12:26:35（TZ 是 Asia/Taipei）
# 驗收：openspec/changes/archive-unapplied-gate-answer/specs/review-late-gate-answer/spec.md「晚答的決定題把卡送回 review」
late_repo() { # <name> <mr 欄位行，空字串就不寫> → 印 repo；卡 c tasks 全勾、report.md 沒有 MR 網址
  local r; r="$(mk_repo "$1" git@gitlab.example.com:g/p.git)"
  git -C "$r" update-ref refs/remotes/origin/main HEAD; git -C "$r" branch -q feat/c/mikaela HEAD
  mkdir -p "$r/openspec/changes/c"
  printf 'schema: opsx\nkind: dev\n' > "$r/openspec/changes/c/.openspec.yaml"
  printf '## 1\n- [x] 1.1 a\n' > "$r/openspec/changes/c/tasks.md"
  printf '# report\n沒有 MR\n' > "$r/openspec/changes/c/report.md"
  { printf 'features:\n  - name: f\n    prs:\n      - name: c\n        branch: feat/c/mikaela\n        status: pending\n'
    [ -z "$2" ] || printf '        %s\n' "$2"
    printf '        changes:\n          - name: c\n            status: pending\n'; } > "$r/openspec/workplan.yaml"
  printf '%s' "$r"
}
late_stage() { # <repo> <gates.md 內容> → 印站名
  printf '%b' "$2" > "$1/openspec/changes/c/gates.md"
  touch -t 202612301226.35 "$1/openspec/changes/c/report.md"
  bash_fn stage_name "$1" c
}
LR="$(late_repo late-pr "")"
assert_eq "$(late_stage "$LR" '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n')" review "要開 MR 的卡晚答送 review 不送 pr"
assert_eq "$(late_stage "$LR" '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:20:00+08:00\nanswered_at: 2026-12-30T12:25:00+08:00\n')" pr "要開 MR 的卡答在 review 之前照舊 pr"
LN="$(late_repo late-none "mr: none")"
late_row() { assert_eq "$(late_stage "$LN" "$1")" "$2" "$3"; }
late_row '## g\ntype: approval\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "approval 不算"
late_row '## g\ntype: decision\nneeds: run\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "帶 needs: run 不算"
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:20:00+08:00\nanswered_at: 2026-12-30T12:25:00+08:00\n' archive "review 之前就答了"
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:28:00+08:00\nanswered_at: 2026-12-30T12:29:00+08:00\n' archive "review 之後才開"
late_row '## g\ntype: decision\nstatus: open\nopened_at: 2026-12-30T12:25:00+08:00\n' archive "還沒答"
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:26:35+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' review "opened_at 等於修改時間仍算開著"
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:26:35+08:00\n' archive "answered_at 等於修改時間不算晚答"
late_row '## g\ntype: decision\nstatus: answered\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "缺 opened_at 判不出"
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 昨天\n' archive "時間讀不懂"
# 卡住提醒 gate（Stop hook 與 coordinate 寫的，type: decision、沒有 needs:）不是要寫回的決定：id 照 bin/lib/gaterule.py 的 STUCK_GATE
late_row '## 卡在接 /review #1\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "卡在接 提醒不算"
late_row '## stale-wait-2\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "stale-wait 提醒不算"
late_row '## drive-stuck-3\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "drive 提醒不算"
late_row '## handed-missing\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' archive "handed-missing 提醒不算"
# 名字只是像提醒的決定題照算：stale-wait 後面不是數字
late_row '## stale-wait-policy\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n' review "只像提醒的 id 照算"
# 別的時區寫的時間照 offset 換算：04:27:00Z 是台北 12:27:00
late_row '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T04:25:00Z\nanswered_at: 2026-12-30T04:27:00Z\n' review "Z 時間換算後晚答"
# 已開 MR 的卡不受影響
LM="$(late_repo late-mr "")"
printf '# report\n\n## MR\nhttps://gitlab.example.com/g/p/-/merge_requests/9\n' > "$LM/openspec/changes/c/report.md"
got="$(late_stage "$LM" '## g\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:00+08:00\nanswered_at: 2026-12-30T12:27:00+08:00\n')"
[ "$got" != review ] || fail "已開 MR 的卡不該回 review"
echo "ok stage"
