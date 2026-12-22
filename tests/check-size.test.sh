#!/usr/bin/env bash
# opsx check 擋 task 的上限，與 explore.md 的 ## 會改的檔案。只查 2026-12-16 之後開的卡。
# 驗收：specs/card-size-limits「一段與一張卡的 task 有上限」、specs/card-folding「進 grill 前比對會改的檔案」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
R="$(mk_repo r)"; cd "$R" || fail "cd"; git branch -M main
C="$R/openspec/changes"
card() { # card <created> <每段幾個 task>…
  rm -rf "$C/x"; mkdir -p "$C/x"; printf 'schema: opsx\ncreated: %s\nkind: dev\nspec_format: when-then\n' "$1" > "$C/x/.openspec.yaml"; shift
  [ $# -eq 0 ] || fill "$C/x/tasks.md" "$@"
}
fill() { # fill <tasks.md> <每段幾個 task>…
  local f="$1" n=0 k i; shift
  for k in "$@"; do n=$((n + 1)); printf '\n## %s. 段\n\n' "$n" >> "$f"; for i in $(seq "$k"); do printf -- '- [ ] %s.%s a\n  - 驗收：R\n  - 測試：t\n' "$n" "$i" >> "$f"; done; done
}
out() { opsx check x 2>&1; }
over() { out | grep '超過'; }
none() { assert_eq "$(over)" "" "$1"; }
says() { case "$(over)" in *"$2"*) ;; *) fail "$1：要含「$2」，拿到：$(out)" ;; esac; assert_rc 1 opsx check x; }

# --- 一般場景 ---
card 2026-12-17 5 5 5; none "3 段各 5 個"
card 2026-12-17 7; says "1 段 7 個" '第 1 段超過 6 個，切成子 change'
card 2026-12-17 2 2 2 2 2 2; says "6 段各 2 個" '超過 5 段，把多的段移到新卡'
# --- 邊界場景 ---
card 2026-12-17 6 6 6 6 6; none "剛好 30 個"
sub() { # sub <子 change 的 task 數>：第 5 段是子 change
  mkdir -p "$C/x/subs/big"; printf '\n## 5. 子 change\n\n- [ ] 5.1 `big`：大的\n' >> "$C/x/tasks.md"; fill "$C/x/subs/big/tasks.md" "$@"
}
card 2026-12-17 1 1 1 1; sub 8; says "子 change 8 個" '子 change 超過 6 個'
card 2026-12-17 1 1 1 1; sub 4 4; says "子 change 兩段共 8 個" '子 change 超過 6 個'
card 2026-12-17 6 6 6 6; sub 6; none "代表子 change 的那一項不另外算"
card 2026-12-17 6 6 6 6; sub 6; sed -i '' 's/^- \[ \] 5.1 `big`.*/&\
- [ ] 5.2 主卡自己的/' "$C/x/tasks.md"; says "共 31 個" '超過 30 個'
card 2026-12-17 6 6 6 6 6; printf '\n## R1. review 退回\n\n- [ ] R1.1 a\n- [ ] R1.2 a\n- [ ] R1.3 a\n- [ ] R1.4 a\n' >> "$C/x/tasks.md"; none "R 段不算"
# --- 舊卡不查 ---
card 2026-12-16 9; none "當天開的卡"
card 2026-12-01 9; none "之前開的卡"

# ========== ## 會改的檔案 ==========
explore() { # explore <## 會改的檔案 段的內容，- 是沒有這一段>
  printf '## 已知\n\n- a\n\n## 待決\n\n## 不做\n\n- c\n\n' > "$C/x/explore.md"
  [ "$1" = - ] || printf '## 會改的檔案\n\n%s\n\n' "$1" >> "$C/x/explore.md"
  printf '## 步驟\n\n- 1 讀卡：done\n- 2 how：已知\n- 3 影響範圍：已知\n- 4 why：已知\n- 5 prototype：已知\n- 6 查資料：已知\n- 7 對照 code：已知\n- 8 待決：待決\n- 9 unslop：done\n' >> "$C/x/explore.md"
}
stage() { bash -c 'source "$1/bin/lib/stage.sh"; stage_name "$2" x' _ "$OPSX_ROOT" "$R"; }
card 2026-12-17; explore -
case "$(out)" in *'## 會改的檔案'*) ;; *) fail "缺這一段要點名：$(out)" ;; esac
assert_rc 1 opsx check x; assert_eq "$(stage)" explore "缺這一段還在 explore"
explore $'<!-- 說明 -->\n- '; case "$(out)" in *'## 會改的檔案'*) ;; *) fail "空的段也算缺：$(out)" ;; esac
explore '- bin/a.sh：foo'; assert_eq "$(out)" "" "有這一段"; [ "$(stage)" != explore ] || fail "有這一段要往下走"
for d in 2026-12-16 2026-12-01; do card "$d"; explore -; assert_eq "$(out)" "" "$d 開的卡不查"; done
grep -q '^## 會改的檔案$' "$OPSX_ROOT/schemas/opsx/templates/explore.md" || fail "explore 範本要有 ## 會改的檔案"
echo ok
