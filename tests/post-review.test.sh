#!/usr/bin/env bash
# opsx post-review <卡>：列出使用者審過之後可能改了行為的檔，確定沒變的由程式先排除。
# 驗收：openspec/changes/map-once-at-mr/specs/post-review-babysit/spec.md「程式先排除確定沒變的改動」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
R="$(mk_repo pr)"; mk_change "$R" m1; C="$R/openspec/changes/m1"
cd "$R"
BR=feat/m1/mikaela
git checkout -q main 2>/dev/null || git checkout -q -b main
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }
commit() { git add -- "$@"; git commit -qm "chore: change $1"; }
put src/a.ts base; put src/b.ts base; put gen/out.json base; put budget.json base; put db/0005_add.sql 'create table orders (tenant text not null, owner text not null, id int);'
printf 'gen/*.json gitlab-generated\nlgen/*.json linguist-generated=true\n' > .gitattributes
put lgen/out.json base
commit src gen lgen budget.json db .gitattributes
git update-ref refs/remotes/origin/main HEAD
git branch -f "$BR" main; git checkout -q "$BR"
put src/mine.ts mine; commit src/mine.ts
BASE="$(git rev-parse HEAD)"; MAIN0="$(git rev-parse main)"
printf 'schema: opsx\ngenerated:\n  - budget.json\n' > "$R/openspec/config.yaml"
approved() { printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/7\n審過：%s 2026-12-16T10:00:00+08:00\n' "$1" > "$C/report.md"; }
reset() { git checkout -q -f "$BR"; git reset -q --hard "$BASE"; git update-ref refs/heads/main "$MAIN0"; git update-ref refs/remotes/origin/main "$MAIN0"; approved "$BASE"; }
# main 上改一個檔，origin/main 跟著走
on_main() { git checkout -q main; put "$1" "$2"; commit "$1"; git update-ref refs/remotes/origin/main HEAD; git checkout -q "$BR"; }
# 兩邊改同一個檔，合併時手動寫成第三種內容
conflict() { # <檔> <解完的內容>
  put "$1" ours; commit "$1"; approved "$(git rev-parse HEAD)"; on_main "$1" theirs
  git merge -q --no-edit main >/dev/null 2>&1 && fail "$1 應該要衝突"
  put "$1" "$2"; git add -- "$1"; git commit -qm "chore: merge main"
}

reset; assert_eq "$(opsx post-review m1)" "" "沒有新 commit"
reset; on_main src/other.ts new; git merge -q --no-edit main
assert_eq "$(opsx post-review m1)" "" "乾淨地合進 main"
reset; put tests/a.test.sh x; put src/a.test.ts x; put src/__tests__/h.ts x; commit tests src
assert_eq "$(opsx post-review m1)" "" "只改測試檔"
reset; put src/a.ts changed; put src/a.test.ts y; commit src
assert_eq "$(opsx post-review m1)" "src/a.ts" "改了程式，測試檔不列"
reset; conflict src/b.ts both
assert_eq "$(opsx post-review m1)" "src/b.ts" "解衝突時自己改的檔"
reset; on_main src/other.ts new; git merge -q --no-commit --no-ff main >/dev/null 2>&1; put src/a.ts sneaked; git add src/a.ts; git commit -qm "chore: merge main"
assert_eq "$(opsx post-review m1)" "src/a.ts" "沒有衝突的合併裡夾帶的改動也要看"
reset; conflict gen/out.json both
assert_eq "$(opsx post-review m1)" "" "gitlab-generated 的檔"
reset; conflict lgen/out.json both
assert_eq "$(opsx post-review m1)" "" "linguist-generated 的檔"
reset; conflict budget.json both
assert_eq "$(opsx post-review m1)" "" "openspec/config.yaml 列的產生檔"
reset; git mv db/0005_add.sql db/0006_add.sql; git commit -qm "chore: renumber"
assert_eq "$(opsx post-review m1)" "" "migration 只改號"
reset; git mv db/0005_add.sql db/0006_add.sql; put db/0006_add.sql 'create table orders (tenant text not null, owner text not null, id bigint);'; commit db
assert_eq "$(opsx post-review m1)" "$(printf "db/0005_add.sql\ndb/0006_add.sql")" "migration 改號又改內容"
reset; git mv src/a.ts src/moved.ts; git commit -qm "chore: move"
assert_eq "$(opsx post-review m1)" "$(printf "src/a.ts\nsrc/moved.ts")" "程式檔改名，兩邊都看"
reset; mkdir -p tests; git mv src/a.ts tests/a.ts; git commit -qm "chore: move to tests"
assert_eq "$(opsx post-review m1)" "src/a.ts" "程式檔改名進測試目錄，少了一個正式的檔"
reset; git mv src/a.ts gen/a.json; git commit -qm "chore: move to gen"
assert_eq "$(opsx post-review m1)" "src/a.ts" "程式檔改名進產生檔的路徑"
reset; put docs/openapi.spec.yaml x; put src/b.spec.ts x; commit docs src
assert_eq "$(opsx post-review m1)" "docs/openapi.spec.yaml" "介面規格不是測試檔，.spec.ts 是"
reset; git rm -q src/a.ts; git commit -qm "chore: drop"
assert_eq "$(opsx post-review m1)" "src/a.ts" "刪掉的檔也要看"
reset; put "src/中文 名.ts" x; commit "src/中文 名.ts"
assert_eq "$(opsx post-review m1)" "src/中文 名.ts" "檔名有中文與空白照原樣印"

# 解衝突時整份留自己的：檔案跟審過的版本一樣，但 main 的修正被蓋掉了，要看
reset; conflict src/b.ts ours
assert_eq "$(opsx post-review m1)" "src/b.ts" "解衝突蓋掉 main 的改動"

# 審後： 之前的改動判斷過了，只列它之後的；那個 sha 不在分支上就從審過的版本算
reset; put src/a.ts changed; commit src/a.ts; printf '審後：%s · 已問\n' "$(git rev-parse HEAD)" >> "$C/report.md"
assert_eq "$(opsx post-review m1)" "" "判斷過的不再列"
put src/b.ts changed; commit src/b.ts
assert_eq "$(opsx post-review m1)" "src/b.ts" "只列判斷之後的"
reset; put src/a.ts changed; commit src/a.ts; printf '審後：1234567 · 沒變\n' >> "$C/report.md"
assert_eq "$(opsx post-review m1)" "src/a.ts" "審後的 sha 不在分支上，從審過的版本算"

# 找不到審過的版本：退出非零、stdout 空，不能被讀成「沒有」
bad() { local out; out="$(opsx post-review m1 2>"$FX/err")" && fail "$1：要退出非零"; assert_eq "$out" "" "$1：stdout 要空"; assert_grep "$2" "$FX/err"; }
reset; git checkout -q main; put src/z.ts z; commit src/z.ts; SIDE="$(git rev-parse HEAD)"; reset; approved "$SIDE"
bad "審過的版本不在分支上" '不在目前分支'
approved 1234567; bad "沒有這個 commit" '不在目前分支'
printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/7\n' > "$C/report.md"; bad "還沒審過" '還沒審過'

# --from-map：從 `## 邏輯表` 那一行的 sha 算起，不看 審過：、審後：
# 驗收：openspec/changes/logic-map-own-diff-rebuild/specs/post-review-babysit/spec.md
mapped() { printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/7\n\n## 邏輯表\n\nopenspec/changes/m1/logic-map.md · %s\n' "$1" > "$C/report.md"; }
remap() { reset; mapped "$BASE"; }
from_map() { # <名> <要印的>：退出 0、stdout 是要印的
  local out; out="$(opsx post-review m1 --from-map 2>"$FX/err")" || fail "$1：要退出 0：$(cat "$FX/err")"
  assert_eq "$out" "$2" "$1"
}
remap; put skills/grill/SKILL.md x; commit skills/grill/SKILL.md
from_map "從邏輯表算起：改了 skill" "skills/grill/SKILL.md"
remap; on_main src/other.ts new; git merge -q --no-edit main
from_map "從邏輯表算起：乾淨地合進 main" ""
remap; put tests/a.test.sh x; commit tests
from_map "從邏輯表算起：只改測試檔" ""
reset; conflict src/b.ts both; mapped "$(git rev-parse HEAD^1)"
from_map "從邏輯表算起：解衝突時改了 src/b.ts" "src/b.ts"
remap
from_map "從邏輯表算起：沒有新 commit" ""
remap; put src/a.ts changed; commit src/a.ts; printf '審過：9999999 2026-12-16T10:00:00+08:00\n' >> "$C/report.md"
from_map "從邏輯表算起：不讀 審過：" "src/a.ts"
remap; put src/a.ts changed; commit src/a.ts; printf '審後：%s · 已問\n' "$(git rev-parse HEAD)" >> "$C/report.md"
from_map "從邏輯表算起：不讀 審後：" "src/a.ts"
reset; put src/a.ts changed; commit src/a.ts; printf '# report\n\n## 邏輯表\nskip：使用者放行（logic-map-failed-1）\n' > "$C/report.md"
from_map "邏輯表 skip：" ""
reset; put src/a.ts changed; commit src/a.ts; printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/7\n' > "$C/report.md"
from_map "沒有邏輯表這一段" ""
bad_map() { local out; out="$(opsx post-review m1 --from-map 2>"$FX/err")" && fail "$1：要退出非零"; assert_eq "$out" "" "$1：stdout 要空"; assert_grep "$2" "$FX/err"; }
reset; mapped "$SIDE"
bad_map "邏輯表的 sha 不在分支上" '邏輯表的版本.*不在目前分支上'
mapped 1234567
bad_map "邏輯表的 sha 沒有這個 commit" '邏輯表的版本.*不在目前分支上'
printf '# report\n\n## 邏輯表\nopenspec/changes/other/logic-map.md · %s\n' "$BASE" > "$C/report.md"
bad_map "邏輯表那一行是別張卡的" '邏輯表那一行讀不懂'
assert_rc 2 opsx post-review
echo ok
