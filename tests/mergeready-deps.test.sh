#!/usr/bin/env bash
# 依賴還沒合的卡不能合併（deps-met-by-open-mr「依賴沒合的 MR 不能合併」）：mergeready 多一條「依賴 <名> 還沒合」，
# 清單由 chain.unmerged_deps 算（依賴的 MR 開了也算還沒合），看板（collect）、opsx merge 與 MR 狀態（mr.sh）都帶進去。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

R="$(mk_repo demo)"
mkdir -p "$R/openspec/changes/down" "$R/openspec/changes/up" "$R/openspec/changes/up2" "$R/openspec/changes/solo" "$R/openspec/changes/archive"
wp() { # <up 的 status> <down 的 depends-on>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: f
    prs:
      - name: up
        branch: feat/up/m
        status: $1
        depends-on: []
        changes:
          - name: up
            status: done
      - name: up2
        branch: feat/up2/m
        status: pending
        depends-on: []
        changes:
          - name: up2
            status: done
      - name: down
        branch: feat/down/m
        status: pending
        depends-on: [$2]
        changes:
          - name: down
            status: done
      - name: solo
        branch: feat/solo/m
        status: pending
        depends-on: []
        changes:
          - name: solo
            status: done
EOF
}
MR_REPORT='## MR\n- https://gitlab.example.com/a/b/-/merge_requests/7\n'
printf "$MR_REPORT" > "$R/openspec/changes/up/report.md"
printf "$MR_REPORT" > "$R/openspec/changes/up2/report.md"

row() { # <卡> <預期的「依賴 … 還沒合」，以、分隔；空字串是沒有> <說明>
  local got
  got="$(python3 -I - "$OPSX_ROOT/bin/lib" "$R" "$1" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import chain, mergeready
MR = {"state": "ready", "head_sha": "abc1234def"}
report = "## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/9 · opened\n審過：abc1234 2026-12-18\n\n## 邏輯表\nopenspec/changes/%s/logic-map.md · abc1234\n" % sys.argv[3]
deps = chain.unmerged_deps(sys.argv[2], sys.argv[3])
got = mergeready.blockers(sys.argv[3], MR, False, "idle", report, "### Review Findings\n沒有待改的項目\n", "", deps)
print("、".join(b for b in got if b.startswith("依賴")))
others = [b for b in got if not b.startswith("依賴")]
assert not others, others
PY
)" || fail "$3：python 失敗"
  assert_eq "$got" "$2" "$3"
}

# 一般場景
wp merged up;  row down "" "up 的 PR merged，沒有這條原因"
wp pending up; mv "$R/openspec/changes/up" "$R/openspec/changes/archive/2026-12-17-up"
row down "" "up 已歸檔，沒有這條原因"
mv "$R/openspec/changes/archive/2026-12-17-up" "$R/openspec/changes/up"
wp pending up; row down "依賴 up 還沒合" "up 的 MR 開了、PR pending，擋"
# 被捨棄的依賴照樣擋，原因寫清楚要人做什麼（design D13）
wp pending up; mv "$R/openspec/changes/up" "$R/openspec/changes/archive/2026-12-17-up"
printf 'schema: opsx\noutcome: declined\n' > "$R/openspec/changes/archive/2026-12-17-up/.openspec.yaml"
row down "依賴 up 已捨棄，改 workplan 或捨棄本卡" "up 被捨棄，擋，原因不是還沒合"
mv "$R/openspec/changes/archive/2026-12-17-up" "$R/openspec/changes/up"; rm "$R/openspec/changes/up/.openspec.yaml"
# 邊界場景
wp pending up; row solo "" "沒有 workplan 依賴不擋"
wp pending "up, up2"; row down "依賴 up 還沒合、依賴 up2 還沒合" "兩個依賴各一條"
# 不在 workplan、沒有 workplan：沒有依賴
row nope "" "不在 workplan 的卡沒有依賴"
mv "$R/openspec/workplan.yaml" "$FX/wp.save"; row down "" "沒有 workplan.yaml 沒有依賴"; mv "$FX/wp.save" "$R/openspec/workplan.yaml"

# 呼叫端都帶進去：collect（看板）、opsx merge、mr.sh 的 MR 狀態
for f in collect.sh merge.sh mr.sh; do
  grep -q 'chain.unmerged_deps' "$OPSX_ROOT/bin/lib/$f" || fail "$f 要把 chain.unmerged_deps 帶進 mergeready"
done
echo ok
