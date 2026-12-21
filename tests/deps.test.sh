#!/usr/bin/env bash
# opsx deps <slug> [--repo <top>]：唯讀，卡的每個 workplan 依賴（所屬 PR 的 depends-on 加上所屬 feature 的 depends-on）印一行 <名字><TAB>merged|archived|open。
# 驗收：openspec/changes/propose-done-to-queue/specs/opsx-coordinate/spec.md「依賴卡已歸檔視同已合」（coordinate 與 opsx deps 共用同一個判斷）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
R="$(mk_repo demo)"
mkdir -p "$R/openspec/changes/archive/2026-11-29-arch" "$R/openspec/changes/archive/2026-11-29-pre-v2" \
  "$R/openspec/changes/b" "$R/openspec/changes/solo" "$R/openspec/changes/fm" "$R/openspec/changes/open-dep"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: base
    prs:
      - name: done
        branch: feat/done/m
        status: merged
        depends-on: []
        changes:
          - name: done
            status: done
      - name: arch
        branch: feat/arch/m
        status: pending
        depends-on: []
        changes:
          - name: arch
            status: pending
      - name: pre
        branch: feat/pre/m
        status: pending
        depends-on: []
        changes:
          - name: pre
            status: pending
      - name: open-dep
        branch: feat/open-dep/m
        status: pending
        depends-on: []
        changes:
          - name: open-dep
            status: pending
      - name: solo
        branch: feat/solo/m
        status: pending
        depends-on: []
        changes:
          - name: solo
            status: pending
  - name: top
    depends-on: [done, open-dep]
    prs:
      - name: b
        branch: feat/b/m
        status: pending
        depends-on: [done, arch, pre, done]
        changes:
          - name: b
            status: pending
EOF
T="$(printf '\t')"

# PR 的 depends-on 照寫的順序、重複的只印一次，接著是 feature 的 depends-on 裡 PR 沒列的
out="$(opsx deps b --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps b: $out"
assert_eq "$out" "done${T}merged
arch${T}archived
pre${T}open
open-dep${T}open" "merged / archived / 只有前綴相同的歸檔不算 / feature 的依賴"

# MR 已開（report.md 的 ## MR 段底下有網址）印 mr-open；只有標題、或網址在別段都還是 open
mkdir -p "$R/openspec/changes/mrup" "$R/openspec/changes/mrbare" "$R/openspec/changes/mrelse" "$R/openspec/changes/down"
printf '# r\n\n## MR\n\n- https://gitlab.example.com/a/b/-/merge_requests/7\n' > "$R/openspec/changes/mrup/report.md"
printf '# r\n\n## MR\n\n（還沒開）\n\n## Consider\n- 見 https://gitlab.example.com/a/b/-/merge_requests/8\n' > "$R/openspec/changes/mrbare/report.md"
printf '# r\n\n## Consider\n- 見 https://gitlab.example.com/a/b/-/merge_requests/9\n' > "$R/openspec/changes/mrelse/report.md"
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: mrs
    prs:
      - name: mrup
        branch: feat/mrup/m
        status: pending
        depends-on: []
        changes:
          - name: mrup
            status: done
      - name: mrbare
        branch: feat/mrbare/m
        status: pending
        depends-on: []
        changes:
          - name: mrbare
            status: done
      - name: mrelse
        branch: feat/mrelse/m
        status: pending
        depends-on: []
        changes:
          - name: mrelse
            status: done
      - name: down
        branch: feat/down/m
        status: pending
        depends-on: [done, arch, mrup, mrbare, mrelse, open-dep]
        changes:
          - name: down
            status: pending
EOF
out="$(opsx deps down --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps down: $out"
assert_eq "$out" "done${T}merged
arch${T}archived
mrup${T}mr-open
mrbare${T}open
mrelse${T}open
open-dep${T}open" "merged / archived / mr-open / 只有 ## MR 標題 / 網址在別段 / 沒有 report.md"
# --branches：apply 疊分支用的清單，跟 map-range 同一份（遞移、還沒合進 main 的依賴的 branch，照走到的順序）
out="$(opsx deps down --branches --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps down --branches: $out"
assert_eq "$out" "feat/mrup/m
feat/mrbare/m
feat/mrelse/m
feat/open-dep/m" "--branches 印還沒合的依賴分支"
out="$(opsx deps solo --branches --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps solo --branches: $out"
assert_eq "$out" "" "沒有依賴時 --branches 不印"

# 沒有依賴：什麼都不印，退出 0
out="$(opsx deps solo --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps solo: $out"
assert_eq "$out" "" "沒有依賴不印"
# 不在 workplan 的卡：沒有依賴
out="$(opsx deps fm --repo "$R" 2>&1)"; assert_eq "$?" 0 "deps fm: $out"
assert_eq "$out" "" "不在 workplan 不印"

# 不給 --repo：用 cwd 的 repo
out="$(cd "$R" && opsx deps b 2>&1)"; assert_eq "$?" 0 "cwd deps b: $out"
assert_eq "$(printf '%s\n' "$out" | head -1)" "done${T}merged" "不給 --repo 讀 cwd 的 repo"

# 沒有這張卡：退出非 0，stderr 含卡名
out="$(opsx deps nope --repo "$R" 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒有這張卡要退出非 0"
case "$out" in *nope*) ;; *) fail "stderr 要含卡名：$out" ;; esac
# 用法錯：沒給 slug
out="$(opsx deps --repo "$R" 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒給 slug 要退出非 0"

# 唯讀：workplan 不變
cp "$R/openspec/workplan.yaml" "$FX/wp.before"
opsx deps b --repo "$R" > /dev/null 2>&1
cmp -s "$R/openspec/workplan.yaml" "$FX/wp.before" || fail "deps 不能改 workplan"

# 依賴成環：stderr 印環的路徑、退出 1、stdout 空（me-20261120-1138-2，specs/workplan-deps「依賴成環要報出來」）
C="$(mk_repo cyc)"
mkdir -p "$C/openspec/changes/a" "$C/openspec/changes/x" "$C/openspec/changes/s" "$C/openspec/changes/fa" "$C/openspec/changes/q" "$C/openspec/changes/t1" "$C/openspec/changes/m2"
cat > "$C/openspec/workplan.yaml" <<'EOF'
features:
  - name: two
    prs:
      - name: a
        status: pending
        depends-on: [b]
      - name: b
        status: pending
        depends-on: [a]
  - name: three
    prs:
      - name: t1
        status: pending
        depends-on: [t2]
      - name: t2
        status: pending
        depends-on: [t3]
      - name: t3
        status: pending
        depends-on: [t1]
  - name: self
    prs:
      - name: s
        status: pending
        depends-on: [s]
  - name: viaf
    depends-on: [fb]
    prs:
      - name: fa
        status: pending
        depends-on: []
  - name: fbf
    prs:
      - name: fb
        status: pending
        depends-on: [fa]
  - name: reach
    prs:
      - name: x
        status: pending
        depends-on: [a]
  - name: clean
    prs:
      - name: q
        status: pending
        depends-on: []
  - name: merged
    prs:
      - name: m1
        status: merged
        depends-on: [m2]
      - name: m2
        status: pending
        depends-on: [m1]
EOF
cycle_case() {  # <卡> <預期環>
  local err; err="$(opsx deps "$1" --repo "$C" 2>&1 >"$FX/cyc.out")"; local rc=$?
  assert_eq "$rc" 1 "成環要退出 1（$1）: $err"
  assert_eq "$err" "deps: 依賴成環：$2" "環的路徑（$1）"
  assert_eq "$(cat "$FX/cyc.out")" "" "成環時 stdout 要空（$1）"
}
cycle_case a "a → b → a"
# MR 開了不算合進 main：環照樣報
mkdir -p "$C/openspec/changes/b"; printf '## MR\n- https://gitlab.example.com/a/b/-/merge_requests/1\n' > "$C/openspec/changes/b/report.md"
cycle_case a "a → b → a"
# --branches 遇到環一樣退出非 0、stdout 空
opsx deps a --branches --repo "$C" >"$FX/cyc.out" 2>/dev/null && fail "--branches 成環要退出非 0"
assert_eq "$(cat "$FX/cyc.out")" "" "--branches 成環時 stdout 要空"
cycle_case t1 "t1 → t2 → t3 → t1"
cycle_case s "s → s"
cycle_case fa "fa → fb → fa"
cycle_case x "a → b → a"
# 別處的環不報：q 沒有依賴，workplan 裡另有環
out="$(opsx deps q --repo "$C" 2>&1)"; assert_eq "$?" 0 "別處的環不報: $out"
assert_eq "$out" "" "q 沒有依賴不印"
# 環經過已合的 PR 不算：m1 已合，m2 等得到
out="$(opsx deps m2 --repo "$C" 2>&1)"; assert_eq "$?" 0 "經過已合 PR 的環不報: $out"
assert_eq "$out" "m1${T}merged" "m2 照常印依賴"
echo "deps ok"
