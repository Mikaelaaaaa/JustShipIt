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
echo "deps ok"
