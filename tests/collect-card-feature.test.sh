#!/usr/bin/env bash
# 每張卡帶所屬 feature 的摘要（feature、主 change x/y、子 change x/y、目前站），沒掛 feature 的卡自成一個。
# 驗收：board-driven-automation/subs/card-feature-line/specs/board-collect/spec.md「每張卡帶所屬 feature 的摘要」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab gh
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
printf '{"id":"cli:agent:list","result":{"agents":[],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"

summary() { # <json> <repo> <slug>：卡的 feature 摘要寫成「feature 主 子 目前站」，目前站空寫 -
  printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
c=[c for c in d["cards"] if c["repo"]==sys.argv[1] and c["slug"]==sys.argv[2]]
if not c: print("沒有這張卡"); sys.exit()
f=c[0]["feature"]; cur=f["current"]
print("%s %s/%s %s/%s %s" % (f["feature"], f["main_done"], f["main_total"], f["sub_done"], f["sub_total"],
      " ".join(x for x in (cur["slug"], cur["stage"]) if x) if cur else "-"))' "$2" "$3"; }
errors_about() { # <json> <source 結尾> <字>：source 以它結尾、message 含那個字的 errors 筆數
  printf '%s' "$1" | python3 -I -c 'import json,sys
print(sum(1 for e in json.load(sys.stdin)["errors"] if e["source"].endswith(sys.argv[1]) and sys.argv[2] in e["message"]))' "$2" "$3"; }

ROOT="$FX/code"; mkdir -p "$ROOT/r/.git" "$ROOT/w/.git"
CH="$ROOT/r/openspec/changes"
base() { # <dir> <slug>：只有 inbox 的卡（stage explore）
  mkdir -p "$1"
  printf 'schema: opsx\ncreated: 2026-11-15\nkind: dev\n' > "$1/.openspec.yaml"
  printf '## 一句話\n\n%s\n' "$2" > "$1/inbox.md"
}
STEPS='## 步驟\n\n- 1 讀卡：done\n- 2 how：已知\n- 3 影響範圍：已知\n- 4 why：skip：x\n- 5 prototype：skip：x\n- 6 查資料：skip：x\n- 7 對照 code：skip：x\n- 8 待決：待決\n- 9 unslop：done\n'
grill_card() { base "$CH/$1" "$1"; printf '## 已知\n\n- x\n\n## 待決\n\n- 選 a 還是 b\n\n## 不做\n\n- x\n\n%b' "$STEPS" > "$CH/$1/explore.md"; }
apply_card() { base "$CH/$1" "$1"; printf '## 1\n\n- [ ] 1.1 a\n' > "$CH/$1/tasks.md"; }
review_card() { base "$CH/$1" "$1"; printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$CH/$1/tasks.md"; printf '{"phase":"apply","step":1,"total":1,"label":"x","tests":"green"}' > "$CH/$1/status.json"; }
archived_card() { base "$CH/archive/2026-11-01-$1" "$1"; }

archived_card pa
apply_card pb; mkdir -p "$CH/pb/subs/s1" "$CH/pb/subs/s2" "$CH/pb/subs/s3"
review_card ps
grill_card lone
archived_card pf
apply_card px; base "$CH/fl" fl
archived_card gone
base "$CH/dup" dup
cat > "$ROOT/r/openspec/workplan.yaml" <<'EOF'
features:
  - name: fb
    prs:
      - name: pa
        status: merged
        changes:
          - name: pa
            status: done
      - name: pb
        status: in-progress
        changes:
          - name: s1
            status: done
          - name: s2
            status: in-progress
          - name: s3
            status: pending
  - name: fs
    prs:
      - name: ps
        status: in-progress
        changes:
          - name: ps
            status: in-progress
  - name: ff
    prs:
      - name: pf
        status: merged
        changes:
          - name: pf
            status: done
  - name: fx
    prs:
      - name: px
        status: in-progress
        changes:
          - name: px
            status: in-progress
          - name: fl
            status: pending
  - name: f1
    prs:
      - name: dup
        status: pending
        changes:
          - name: dup
            status: pending
  - name: f2
    prs:
      - name: dup
        status: pending
        changes:
          - name: dup
            status: pending
EOF
# 卡 dd 先在 feature fa（PR aa 沒有 subs/），又是 feature fb2 的 PR（有 subs/）：feature 與 session 要是同一個
mkdir -p "$ROOT/v/.git"
base "$ROOT/v/openspec/changes/dd" dd; mkdir -p "$ROOT/v/openspec/changes/dd/subs/s1"
base "$ROOT/v/openspec/changes/aa" aa
cat > "$ROOT/v/openspec/workplan.yaml" <<'EOF'
features:
  - name: fa
    prs:
      - name: aa
        status: pending
        changes:
          - name: dd
            status: pending
  - name: fb2
    prs:
      - name: dd
        status: pending
        changes:
          - name: s1
            status: pending
EOF
# workplan 讀不懂的 repo
base "$ROOT/w/openspec/changes/c2" c2
printf 'features: oops\n' > "$ROOT/w/openspec/workplan.yaml"

J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"

# Scenario 卡的 feature 摘要照 workplan 算：一般場景
assert_eq "$(summary "$J" r pb)" "fb 1/2 1/3 pb apply" "feature 底下兩個 PR，pb 掛三個子 change 完成一個"
assert_eq "$(summary "$J" r ps)" "fs 0/1 0/0 ps review" "沒有 subs/ 的 PR 不算子 change"
assert_eq "$(summary "$J" r lone)" "lone 0/1 0/0 lone grill" "不在 workplan 的卡自成一個 feature"
# 邊界場景
assert_eq "$(summary "$J" r pf)" "ff 1/1 0/0 -" "全部合併時目前站是空"
assert_eq "$(summary "$J" r fl)" "fx 0/1 0/0 px apply" "平放的 change 算它的 PR 的 feature，不算子 change"
assert_eq "$(summary "$J" r gone)" "gone 1/1 0/0 -" "不在 workplan 的已歸檔卡自成 feature、照合併算"
assert_eq "$(summary "$J" r pa)" "fb 1/2 1/3 pb apply" "已歸檔的 PR 卡也帶它的 feature"
# D28：看板靠 standalone 分「已封存」與「已合併」，自成 feature 的卡才是 true
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
print(" ".join("%s=%s" % (s, [c for c in d["cards"] if c["repo"]=="r" and c["slug"]==s][0]["feature"]["standalone"]) for s in ("gone", "lone", "pf", "pa")))')" \
  "gone=True lone=True pf=False pa=False" "自成 feature 的卡 standalone 是 true，workplan feature 是 false"

# session 行照舊收 fb，計數跟卡上的摘要同一個值
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys
print(" ".join("%s %s/%s %s/%s" % (s["feature"], s["main_done"], s["main_total"], s["sub_done"], s["sub_total"]) for s in json.load(sys.stdin)["sessions"] if s["repo"] == "r"))')" "fb 1/2 1/3" "sessions[] 只收有 subs/ 的 feature"

# Scenario 一張卡只對一個 feature
assert_eq "$(summary "$J" r dup)" "f1 0/1 0/0 dup explore" "同時在兩個 feature 取先出現的"
assert_eq "$(errors_about "$J" /r/openspec/workplan.yaml dup)" 1 "errors 一筆說 dup 同時在兩個 feature：$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["errors"])')"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys
print([e["message"] for e in json.load(sys.stdin)["errors"] if "dup" in e["message"]][0])' | grep -c 'f1.*f2')" 1 "那筆 errors 指名 f1 與 f2"

# 先出現的 feature 沒有子殼、後一個有：卡的 feature 取 fa，session 也不歸 fb2
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys
c=[c for c in json.load(sys.stdin)["cards"] if c["repo"]=="v" and c["slug"]=="dd"][0]
print(c["feature"]["feature"], c.get("session", "none"))')" "fa none" "feature 與 session 取同一個 feature"

# Scenario workplan 讀不懂時卡照舊列出
assert_eq "$(summary "$J" w c2)" "c2 0/1 0/0 c2 explore" "workplan 讀不懂：卡照舊列出、自成一個 feature"
assert_eq "$(errors_about "$J" /w/openspec/workplan.yaml "")" 1 "errors 一筆指到這個 workplan.yaml"

# Scenario 一個 feature 的 changes 讀不懂只影響它（D20）：好的 feature 摘要與 sessions 照算，壞的那個的卡自成 feature、errors 記一筆
ROOT2="$FX/code2"; mkdir -p "$ROOT2/v/.git"; V="$ROOT2/v/openspec/changes"
base "$V/good" good; printf '## 1\n\n- [ ] 1.1 a\n' > "$V/good/tasks.md"; mkdir -p "$V/good/subs/g1"
base "$V/bad" bad
cat > "$ROOT2/v/openspec/workplan.yaml" <<'EOF'
features:
  - name: fbad
    prs:
      - name: bad
        status: pending
        changes: oops
  - name: fgood
    prs:
      - name: good
        status: in-progress
        changes:
          - name: g1
            status: done
EOF
J="$(opsx collect --root "$ROOT2")"; assert_eq "$?" 0 "collect rc（一個 feature 壞）: $J"
assert_eq "$(summary "$J" v good)" "fgood 0/1 1/1 good apply" "好的 feature 照算"
assert_eq "$(summary "$J" v bad)" "bad 0/1 0/0 bad explore" "壞的 feature 的卡自成一個 feature"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys
print(" ".join(s["feature"] for s in json.load(sys.stdin)["sessions"]))')" "fgood" "sessions[] 照收好的 feature"
assert_eq "$(errors_about "$J" /v/openspec/workplan.yaml fbad)" 1 "errors 一筆指名壞的 feature：$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["errors"])')"
echo "collect-card-feature ok"
