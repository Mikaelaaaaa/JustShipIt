#!/usr/bin/env bash
# references/principles/INDEX.md 的固定讀清單，與各站 skill 指到自己那一列。specs/principles-fixed-reads/spec.md。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
IDX="$OPSX_ROOT/references/principles/INDEX.md"
assert_file "$IDX"

# ponytail 檔照上游原樣：上游 DietrichGebert/ponytail .agents/rules/ponytail.md @ 96608e0 的 sha256
PT="$OPSX_ROOT/references/principles/ponytail.md"
assert_file "$PT"
assert_eq "$(shasum -a 256 "$PT" | cut -d' ' -f1)" ca99e5958383063029b206c7c50a0eaad1c29914a362bedd46033ec16b537e1e "ponytail.md 要跟上游 96608e0 逐字相同"
grep -qF '| `references/principles/ponytail.md` | ponytail `.agents/rules/ponytail.md` | v5.3.3 @ 96608e0 |' "$OPSX_ROOT/UPSTREAM.md" \
  || fail "UPSTREAM.md 缺 ponytail.md 那一列"
# 併入 CLAUDE.md 時漏掉的兩條
grep -qF 'Bug fix: before you edit, grep every caller of the function you touch, then fix the root cause once in the shared code.' "$PT" \
  || fail "ponytail.md 缺 bug fix 先 grep caller 那條"
grep -qF 'Comment only the why the code cannot show, in one line.' "$PT" || fail "ponytail.md 缺註解只寫 why 那條"

# 固定讀清單照 inbox 表逐列
grep -qF '## 固定讀的清單' "$IDX" || fail "INDEX 缺「固定讀的清單」段"
for row in \
  '| explore 寫方向、grill 寫每個 D 與選項、propose 寫 design.md 每個 D | ponytail、model-the-domain、foundational-thinking、type-system-discipline、boundary-discipline、redesign-from-first-principles |' \
  '| apply 每個 task 開工前 | ponytail、model-the-domain；kind 是 bug-fix 時加 fix-root-causes |' \
  '| apply 或任何站寫 gate 的選項 | 同 grill 那列 |' \
  '| review Agent B | ponytail、ponytail-review |' \
  '| review Agent C | attack-the-premise、test-behavior-not-implementation |' \
  '| 協調者判 gate | 先讀卡片 `spec:` 指的規格，再讀同 grill 那列 |'; do
  grep -qF -- "$row" "$IDX" || fail "固定讀清單缺列：$row"
done
# 邊界：沒有 spec: 欄就是沒有規格
grep -qF '卡片沒有 `spec:` 欄時只讀原則，視為沒有規格' "$IDX" || fail "INDEX 要寫明沒有 spec: 欄就是沒有規格"

# 不寫死規格路徑
! grep -qF 'openspec/changes/knowledge/attachments' "$IDX" || fail "INDEX 不可寫死 Agentory 規格路徑"

# 衝突時架構原則優先；理由要點名原則檔
grep -qF '資料結構、權限、欄位用途這類問題，model-the-domain、type-system-discipline、foundational-thinking 優先於 ponytail 的「最短 diff」' "$IDX" \
  || fail "INDEX 要寫明架構原則優先於 ponytail"
grep -qF '理由要點名讀過的原則檔，不能只寫最小改動' "$IDX" || fail "INDEX 要寫明理由要點名原則檔"

# 每支 skill 指到自己那一列
skill_points() { # <skill> <時機>
  grep -F '固定讀的清單' "$OPSX_ROOT/skills/$1/SKILL.md" | grep -qF -- "$2" \
    || fail "skills/$1/SKILL.md 沒有一句指向固定讀的清單並寫明時機「$2」"
}
skill_points explore '寫方向'
skill_points grill '寫每個 D 與選項'
skill_points propose '寫 design.md 每個 D'
skill_points apply '每個 task 開工前'
skill_points review 'Agent B'
skill_points review 'Agent C'

# apply 原有「碰到才讀」那句仍在
grep -qF 'Principles are read when the situation calls for them' "$OPSX_ROOT/skills/apply/SKILL.md" \
  || fail "apply 的「碰到才讀」那句要留著"

echo "principles: ok"
