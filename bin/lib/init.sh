#!/usr/bin/env bash
# opsx init：repo 層（在 repo 根目錄跑）與 --global（裝一次）。要求檔 §3.6「CLI helper」。
# 重跑冪等：設定與登記已有就印「已有」不動；openspec/schemas/opsx 的範本與 specs 區塊每次都覆寫成插件版。

opsx_init() {
  case "${1:-}" in
    --global) init_global ;;
    --check) init_check || exit 1 ;;
    "") init_repo ;;
    *) die "init 只接受 --global 或 --check，收到：$1" ;;
  esac
}

# ---------- 全域 ----------
init_global() {
  local state="$OPSX_STATE_DIR" bindir="${OPSX_BIN_DIR:-$HOME/.local/bin}"
  # collect / answer / hooks 用 tomllib，要 3.11+；macOS 內建 /usr/bin/python3 是 3.9。現在不講，第二台機器會 502 到底。
  python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null \
    || die "init --global: PATH 上的 python3 要 3.11 以上（有 tomllib），現在是 $(python3 --version 2>&1)。pyenv 或 brew 裝一個再跑"
  ensure_dir "$state"; ensure_dir "$bindir"
  # 授權閘門信任的核准與授權（bin/lib/authz.py）。放在 state 目錄的兄弟，不在任何 session 的 additionalDirectories 內，沙盒內寫不進去
  ensure_dir "${state%/}-protected"; chmod 700 "${state%/}-protected"

  # 記下 python3 背後真正的執行檔，opsx 和 hooks 只叫它（bin/lib/python.sh）。路徑不同就覆寫：
  # pyenv 換版本後舊路徑會失效，重跑這裡是唯一的修法。
  # 在 venv（含 pyenv-virtualenv）裡改記 base：venv 一刪記下的路徑就失效，而 opsx 只用 stdlib，base 不缺東西。
  # base 原樣記、不 realpath：brew 的 opt/ symlink 解開會指到帶 patch 版號的 Cellar 目錄，brew upgrade 就失效。
  local probe venv_prefix exe base py old=""
  probe="$(python3 -I -c 'import sys; print(sys.prefix if sys.prefix != sys.base_prefix else ""); print(sys.executable); print(sys._base_executable)')" \
    || die "init --global: 問不到 PATH 上 python 的路徑（上面是 python 的錯誤）"
  { IFS= read -r venv_prefix; IFS= read -r exe; IFS= read -r base; } <<< "$probe"
  py="$exe"
  if [ -n "$venv_prefix" ]; then
    [ "$base" != "$exe" ] && [ -f "$base" ] && [ -x "$base" ] \
      || die "init --global: PATH 上的 python 在 venv（${venv_prefix}）裡，拿不到可用的 base interpreter（sys._base_executable = ${base}）。離開 venv 再跑"
    py="$base"; say "init --global: 偵測到 venv（${venv_prefix}），改記它的 base interpreter"
  fi
  [ -f "$state/python" ] && IFS= read -r old < "$state/python" || true
  if [ "$old" = "$py" ]; then say "init --global: python 已有（${py}）"
  else
    printf '%s\n' "$py" > "$state/python"
    if [ -n "$old" ]; then say "init --global: python 從 $old 換成 $py"; else say "init --global: python 記為 $py"; fi
  fi

  write_if_missing "$state/sources.toml" '# opsx 同步來源。opsx init 在每個 repo 跑時會自動補 gitlab / github；obsidian 在這裡填。
# gitlab 的 [[source]] 要加 assignee = "<GitLab 帳號名>"（opsx sync 用它篩 issue，不用 @me），沒填會報錯。
# [obsidian]
# vault = "/path/to/vault"
# folder = "01-Projects/inbox"
#
# HTTP issue 平台：一張表一個平台，拉指派給 assignee、status 在 statuses 裡的 issue（opsx sync --source api）。
# token_file 的內容是 key，只放在 Authorization: Bearer header。沒設 path 的進待分類；設了就直接建殼進那個 opsx repo。
# fields 是回應 JSON 的欄位名；分頁跟著 next_cursor 拉到沒有為止，每頁帶 limit。
# name 設定後不要改：卡的 source 以 name 開頭，改了會替每張 issue 重建一張卡，舊卡不再更新。
# [[api]]
# name = "acme"
# base_url = "https://issues.example"
# token_file = "/path/to/key"
# list_path = "/api/v1/projects/{project}/issues"
# issue_path = "/api/v1/projects/{project}/issues/{id}"
# projects = ["p1"]
# assignee = "u-123"
# statuses = ["todo", "in_progress", "backlog"]
# limit = 100
# path = "/path/to/opsx-repo"
# [api.fields]
# items = "data"
# next_cursor = "nextCursor"
# cursor_param = "cursor"
# id = "id"
# key = "displayId"
# title = "title"
# body = "description"
# status = "status"
# assignees = "assigneeIds"
# updated = "updatedAt"
# comments = "comments"
# comment_author = "authorName"
# comment_time = "createdAt"
# comment_body = "body"
'
  # 「這個 repo 永遠」的授權只在受保護位置（bin/lib/authz.py）；state 目錄的舊 grants.toml 搬過去，之後不再讀
  local moved
  moved="$("$py" -I "$OPSX_ROOT/bin/lib/authz.py" migrate "$state")" || die "init --global: 搬舊 grants.toml 失敗"
  [ -z "$moved" ] || say "$moved"
  write_if_missing "${state%/}-protected/grants.toml" "$("$py" -I "$OPSX_ROOT/bin/lib/authz.py" header)"$'\n'
  write_if_missing "$state/workspaces.toml" '# repo ↔ herdr workspace。opsx init 在 repo 裡跑時問一次；指派時也會自動記。
[repos]
'
  local term_line='# terminal_app = "Warp"'
  case "${TERM_PROGRAM:-}" in
    WarpTerminal) term_line='terminal_app = "Warp"' ;;
    ghostty) term_line='terminal_app = "Ghostty"' ;;
    iTerm.app) term_line='terminal_app = "iTerm"' ;;
    Apple_Terminal) term_line='terminal_app = "Terminal"' ;;
  esac
  write_if_missing "$state/config.toml" "# opsx 全域設定。terminal_app：看板「開啟 pane」切完 herdr 焦點後帶到前景的終端機 app（open -a 認得的名稱）。
$term_line
"
  local link="$bindir/opsx"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$OPSX_ROOT/bin/opsx" ]; then
    say "init --global: $link 已有"
  elif [ -e "$link" ]; then
    warn "$link 已存在且不是 opsx 的 symlink，沒動它"
  else
    ln -s "$OPSX_ROOT/bin/opsx" "$link"
    say "init --global: ln -s $OPSX_ROOT/bin/opsx → $link"
  fi
  case ":$PATH:" in *":$bindir:"*) ;; *) warn "$bindir 不在 PATH 裡，記得加" ;; esac

  if interactive; then
    ask_global_sources "$state/sources.toml"
  else
    say "init --global: 非互動，obsidian 來源略過（之後改 $state/sources.toml）"
  fi
  # herdr 看板：把這個 plugin 根目錄掛進 herdr（herdr-plugin.toml 在根目錄）。沒裝 herdr 就跳過。
  if command -v herdr >/dev/null 2>&1; then
    local plist
    if ! plist="$(herdr plugin list 2>&1)"; then
      warn "herdr 在但叫不到（${plist}）；看板 plugin 沒掛，herdr 起來後再跑一次 opsx init --global"
    elif printf '%s' "$plist" | grep -q 'opsx-board'; then say "init --global: herdr plugin opsx-board 已掛"
    elif herdr plugin link "$OPSX_ROOT" >/dev/null; then say "init --global: herdr plugin link ${OPSX_ROOT}（看板 action open-board、pane board）"
    else die "init --global: herdr plugin link 失敗（上面是 herdr 的錯誤）"; fi
  else
    say "init --global: 沒有 herdr，看板 plugin 略過（裝了 herdr 再跑一次）"
  fi
  merge_claude_settings "$py" --template "$OPSX_ROOT/templates/settings.opsx.json"
  warn_skill_clashes
  write_coordinator_settings "$py" "$state"
  install_launch_jobs "$state" "$bindir"
  # codex：只印步驟不代做。信任 hook 本來就要人在 codex 畫面上按，config.toml 是使用者的設定
  if command -v codex >/dev/null 2>&1; then
    say "init --global: 要讓 opsx 的閘門在 codex worker 上也生效（dispatch 派 codex autopilot 要求這步），在 terminal 跑："
    say "  codex plugin marketplace add $OPSX_ROOT"
    say "  codex plugin add opsx-workflow@opsx-workflow"
    say "  然後開一次 codex，啟動畫面「Hooks need review」選 Trust all and continue。opsx 更新後要重跑這三步，codex 的信任綁 plugin 內容"
  else
    say "init --global: 沒找到 codex。之後裝了 codex、要派 codex autopilot，先重跑 opsx init --global，或照 docs/setup.md 把 opsx 裝進 codex"
  fi
  say "init --global: 設定在 $state"
  say "init --global: 開協調者：在 herdr pane 跑 opsx lead"
}

# 使用者層 Claude Code settings：CLAUDE_CONFIG_DIR 優先，沒設才用 ~/.claude。
# 沙盒不讓沒登記的目錄可寫，裝完 opsx 的 session 才不用人手動開權限（herdr socket 只給主控 session，見 write_coordinator_settings）。
claude_settings_file() { printf '%s/settings.json' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; }

# 插件 skill 名 → 撞到的 Claude Code 內建指令；沒撞印空。
# shortcut: [已評估] 手維護的已知表，內建指令改名或新增時更新；Claude Code 沒有可查的清單
builtin_command_for() { # <skill 名>
  case "$1" in
    review) printf 'code-review' ;;
  esac
}

# 使用者層、專案層（在 repo 裡時）的 skills 目錄名跟插件 skills/ 同名就警告。只警告：可能是刻意留的個人版本，opsx 不動使用者的檔案。
# 另外列出插件 skill 名撞內建指令的：手打短名會跑到內建。
warn_skill_clashes() {
  local top plugin_skills dirs=() dir skill name real builtin advice paths seen=$'\n' hit=$'\n' found=""
  top="$(git_toplevel)"
  plugin_skills="$(cd "$OPSX_ROOT/skills" && pwd -P)"
  dirs+=("$(dirname "$(claude_settings_file)")/skills")
  [ -z "$top" ] || dirs+=("$top/.claude/skills")
  for dir in "${dirs[@]}"; do
    for skill in "$dir"/*/; do
      [ -f "$skill/SKILL.md" ] || continue
      name="$(basename "$skill")"
      [ -d "$OPSX_ROOT/skills/$name" ] || continue
      real="$(cd "$skill" && pwd -P)"
      case "$real/" in "$plugin_skills"/*) continue ;; esac
      case "$seen" in *$'\n'"$real"$'\n'*) continue ;; esac
      seen="$seen$real"$'\n'
      case "$hit" in *$'\n'"$name"$'\n'*) ;; *) hit="$hit$name"$'\n' ;; esac
      found="$found$name"$'\t'"${skill%/}"$'\n'
    done
  done
  # 同一個名字兩層各有一份時只警告一次、列出全部路徑；Claude Code 的同名優先順序沒有查證，不說哪份會贏
  for name in $hit; do
    builtin="$(builtin_command_for "$name")"
    advice="要用插件的就把它們搬走或改名"
    [ -z "$builtin" ] || advice="把這些都搬走後手打斜線加短名「${name}」會跑到內建指令「${builtin}」，一律打 /opsx-workflow:${name}"
    paths="$(awk -F'\t' -v n="$name" '$1 == n { printf "%s%s", sep, $2; sep = "、" }' <<< "$found")"
    warn "skill 同名：${paths} 跟 opsx 插件的 skills/${name} 同名，手打斜線加短名「${name}」可能跑到其中一份，模型也可能選錯。${advice}；刻意留的就忽略這行"
  done
  for skill in "$OPSX_ROOT"/skills/*/; do
    name="$(basename "$skill")"
    case "$hit" in *$'\n'"$name"$'\n'*) continue ;; esac
    builtin="$(builtin_command_for "$name")"
    [ -z "$builtin" ] || warn "插件 skill ${name} 與內建指令「${builtin}」撞名：手打斜線加短名「${name}」會跑到內建指令，要用 /opsx-workflow:${name}"
  done
}

merge_claude_settings() { # <python> <claude-settings.py 的參數…>
  local py="$1" file out; shift
  file="$(claude_settings_file)"
  out="$("$py" -I "$OPSX_ROOT/bin/lib/claude-settings.py" --file "$file" "$@")" \
    || die "init: 沒改 ${file}（上面是原因）"
  case "$out" in
    created) say "init: 建 ${file}（標準設定）" ;;
    changed) say "init: 標準設定合併進 ${file}（原檔備份在 ${file}.opsx-bak）" ;;
    *) say "init: ${file} 的設定已有" ;;
  esac
}

# 主控 session（opsx coordinator）要呼叫 herdr，沙盒預設擋 herdr socket；使用者層標準設定不開它（任何 session 連上 herdr
# 就能用 herdr pane run 在沒有沙盒的 pane 裡跑指令），所以只給主控 session：合併進一個檔，啟動時用 claude --settings 帶。
# 用合併不用覆寫，使用者手加在這個檔的鍵（additionalDirectories、enabledPlugins）才會留著。
# 一般 agent 照 main 原設計走 hooks/opsx-herdr-queue.sh。這個檔在標準設定的 denyWrite 裡。
write_coordinator_settings() { # <python> <state>
  local py="$1" f="$2/coordinator-settings.json" out
  out="$("$py" -I "$OPSX_ROOT/bin/lib/claude-settings.py" --file "$f" --template "$OPSX_ROOT/templates/settings.coordinator.json")" \
    || die "init --global: 沒改 ${f}（上面是原因）"
  case "$out" in
    created) say "init --global: 寫 ${f}；主控 session 用 opsx lead 啟動（它帶 --settings ${f}，開 herdr socket，一般 agent 不給）" ;;
    changed) say "init --global: 寫 ${f}；主控 session 用 opsx lead 啟動（它帶 --settings ${f}，開 herdr socket，一般 agent 不給）；原檔備份在 ${f}.opsx-bak" ;;
    *) say "init --global: ${f} 已有" ;;
  esac
}

# repo 根目錄會變成每個 session 的可寫目錄：它是 $HOME、$HOME 的上層、或 state 目錄的上層（家目錄是 git repo 時就會發生）
# 就等於把家目錄或授權檔開給所有 session，直接拒絕。openspec/、sources.toml 與 settings 都還沒寫；state 目錄要先建好才能解析實體路徑。
refuse_broad_writable() { # <repo 主 checkout 根>
  local top="$1" d
  for d in "$HOME" "$OPSX_STATE_DIR"; do
    case "$(cd "$d" && pwd -P)/" in
      "$top"/*) die "init: $top 是 ${d} 的上層（或就是它），開成可寫目錄範圍太大；到更深的 repo 根目錄再跑 opsx init" ;;
    esac
  done
  # opsx 自己的 repo 本來就要登記，所以這裡只警告：登記後所有 session 都能改 opsx 程式碼，之後在沙盒外跑它就是執行被改過的程式
  case "$(cd "$OPSX_ROOT" && pwd -P)/" in
    "$top"/*) warn "$top 裡有 opsx 程式碼（OPSX_ROOT=${OPSX_ROOT}）：登記後所有 session 都能改它，之後在沙盒外跑 opsx（看板、opsx answer --grant）就是執行被改過的程式碼；這是 opsx 自己的 repo 就照做，否則請確認" ;;
  esac
}

# opsx init --check：只讀。使用者層 settings 缺標準設定的項目就逐項印出、exit 1；在 repo 裡再看該 repo 是否在可寫目錄、有沒有信任，
# 裝了 opsx schema 的 repo 再比 spec 範本與 specs 區塊是不是插件版
init_check() {
  local file out rc=0 top args=()
  file="$(claude_settings_file)"
  top="$(git_toplevel)"
  [ -z "$top" ] || args+=(--add-dir "$top")
  out="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/claude-settings.py" --file "$file" --template "$OPSX_ROOT/templates/settings.opsx.json" ${args[@]+"${args[@]}"} --check)" || rc=$?
  case "$rc" in
    0) say "init --check: ${file} 與標準設定一致" ;;
    3) printf '%s\n' "$out"; say "init --check: ${file} 和標準設定不一致，上面是缺的項目。全域的跑 opsx init --global，repo 的在那個 repo 根目錄跑 opsx init" ;;
    *) die "init --check: 比對失敗（上面是原因）" ;;
  esac
  warn_skill_clashes
  # rehash 正常只持續數秒；5 分鐘內的可能還在跑，不報
  local lock="$HOME/.pyenv/shims/.pyenv-shim"
  if [ -n "$(find "$lock" -mmin +5 2>/dev/null)" ]; then
    say "init --check: ${lock} 是 pyenv rehash 的鎖檔，已存在超過 5 分鐘，多半是 rehash 被中斷後殘留；它會讓每個新 shell 卡在等鎖（dispatch 的新 pane 起不來）。確認沒有 rehash 在跑再刪掉它"
    rc=1
  fi
  check_launch_path || rc=1
  [ -z "$top" ] || warn_untrusted "$top"
  local dst="$top/openspec/schemas/opsx" overlay="$OPSX_ROOT/schemas/opsx" spec_rc=0 block
  if [ -n "$top" ] && [ -d "$dst" ]; then
    cmp -s "$dst/templates/spec.md" "$overlay/templates/spec.md" \
      || { say "init --check: $dst/templates/spec.md 的 spec 範本與插件版不同"; spec_rc=1; }
    if [ ! -f "$dst/schema.yaml" ]; then
      say "init --check: $dst/schema.yaml 不在"; spec_rc=1
    elif ! block="$(specs_block "$dst/schema.yaml" 2>&1)"; then
      say "init --check: $dst/schema.yaml 讀不到 specs 區塊（${block}）"; spec_rc=1
    elif [ "$block" != "$(cat "$overlay/artifacts-specs.yaml")" ]; then
      say "init --check: $dst/schema.yaml 的 specs instruction 與插件版不同"; spec_rc=1
    fi
    [ "$spec_rc" = 0 ] || say "init --check: 在 $top 跑 opsx init 換成插件版"
  fi
  [ "$rc" = 0 ] && [ "$spec_rc" = 0 ]
}

# coordinate 的 plist 裝過時，比對它的 PATH 與現在 node、claude 所在目錄，缺的逐項印出、回非 0。
# PATH 上找不到 node 或 claude 也報、回非 0：coordinate 代跑與一次性要它們（D24）。
# 沒裝過（不是 macOS、還沒跑 --global）不報，那是 --global 的事
check_launch_path() {
  local plist="${OPSX_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}/com.opsx.coordinate.plist" lpath tool d ok=0
  [ -f "$plist" ] || return 0
  lpath="$("$OPSX_PY" -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")).get("EnvironmentVariables",{}).get("PATH",""))' "$plist")" || {
    say "init --check: ${plist} 讀不了，跑 opsx init --global 重寫"; return 1; }
  for tool in node claude; do
    d="$(command -v "$tool")" || {
      say "init --check: PATH 上找不到 ${tool}，coordinate 代跑測試或叫一次性 claude 會失敗；裝好後跑 opsx init --global 更新"; ok=1; continue; }
    d="$(dirname "$d")"
    case ":$lpath:" in
      *":$d:"*) ;;
      *) say "init --check: coordinate 的 launchd PATH 少了 ${d}（${tool} 所在目錄），coordinate 代跑測試或叫一次性 claude 會找不到它；跑 opsx init --global 更新"; ok=1 ;;
    esac
  done
  return "$ok"
}

# 兩支 launchd job：每天 09:00 跑 opsx sync（board-inbox），每 5 分鐘跑一輪 opsx coordinate（opsx-coordinate）。
# launchd 的 PATH 只有 /usr/bin:/bin，找不到 glab / gh、pyenv 的 python3（要 3.11 的 tomllib）、nvm 的 openspec，所以把這些目錄寫進 plist。
# coordinate 另帶 HERDR_ENV=1：collect 已不看它，留著只因無害（status.sh 的 pane metadata 鏡像才認它）。
# OPSX_LAUNCH_AGENTS_DIR / OPSX_LAUNCHCTL 讓測試不碰真的 ~/Library 與 launchctl。
install_launch_jobs() { # <state> <bindir>
  local state="$1" bindir="$2" lc="${OPSX_LAUNCHCTL:-launchctl}"
  if ! command -v "$lc" >/dev/null 2>&1; then say "init --global: 沒有 launchctl（不是 macOS），每日同步與 coordinate 略過，要跑就手動 opsx sync / opsx coordinate"; return; fi
  local path d tool tooldirs=()
  path="$bindir:/opt/homebrew/bin"
  # coordinate 代跑白名單指令要 nvm 的 node 與 pnpm（跟 node 同目錄）；claude 也記進來
  for tool in node claude; do
    if d="$(command -v "$tool")"; then tooldirs+=("$(dirname "$d")")
    else say "init --global: PATH 上找不到 ${tool}，coordinate 的 launchd PATH 沒帶它的目錄；裝好後重跑 opsx init --global"; fi
  done
  for d in "$(dirname "$(cat "$state/python")")" "$(dirname "$(command -v openspec 2>/dev/null || echo /usr/bin/x)")" ${tooldirs[@]+"${tooldirs[@]}"} /usr/local/bin /usr/bin /bin; do
    case ":$path:" in *":$d:"*) ;; *) path="$path:$d" ;; esac
  done
  install_launch_job "$lc" "$state" "$bindir" "$path" com.opsx.sync sync 每日同步 "每天 09:00" \
    '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>9</integer><key>Minute</key><integer>0</integer></dict>' ''
  # coordinate 派工時記、relaunch 時比的帳號，要跟 pane 裡的 claude 讀同一份設定檔（account.py 照 CLAUDE_CONFIG_DIR 找）
  local env='<key>HERDR_ENV</key><string>1</string>'
  [ -z "${CLAUDE_CONFIG_DIR:-}" ] || env="$env<key>CLAUDE_CONFIG_DIR</key><string>$CLAUDE_CONFIG_DIR</string>"
  install_launch_job "$lc" "$state" "$bindir" "$path" com.opsx.coordinate coordinate coordinate "每 5 分鐘" \
    '<key>StartInterval</key><integer>300</integer>' "$env"
}

install_launch_job() { # <launchctl> <state> <bindir> <PATH> <label> <opsx 子命令> <名稱> <時間說明> <排程 plist 片段> <額外環境變數 plist 片段>
  local lc="$1" state="$2" bindir="$3" path="$4" label="$5" cmd="$6" name="$7" when="$8" schedule="$9" env="${10}"
  local dir="${OPSX_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
  local plist="$dir/$label.plist" domain="gui/$(id -u)" out="$state/$cmd.out"
  ensure_dir "$dir"
  cat > "$plist.tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$bindir/opsx</string><string>$cmd</string></array>
  $schedule
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>$path</string><key>OPSX_STATE_DIR</key><string>$state</string>$env</dict>
  <key>StandardOutPath</key><string>$out</string>
  <key>StandardErrorPath</key><string>$out</string>
</dict>
</plist>
EOF
  local changed=1
  if cmp -s "$plist.tmp" "$plist"; then changed=0; rm "$plist.tmp"; say "init --global: $plist 已有"
  else mv "$plist.tmp" "$plist"; say "init --global: 寫 ${plist}（${name}，${when}）"; fi
  # launchd 只在 bootstrap 時讀 plist：已載入而內容變了，要先 bootout 才會用新的 PATH
  if "$lc" print "$domain/$label" >/dev/null 2>&1 && [ "$changed" = 1 ]; then
    "$lc" bootout "$domain/$label" || die "init --global: launchctl bootout $domain/$label 失敗"
  fi
  if "$lc" print "$domain/$label" >/dev/null 2>&1 && [ "$changed" = 0 ]; then
    say "init --global: ${name} $label 已載入"
  elif "$lc" bootstrap "$domain" "$plist"; then
    say "init --global: ${name} $label 載入了，${when}跑 opsx ${cmd}，輸出在 $out"
  else
    die "init --global: launchctl bootstrap $domain $plist 失敗"
  fi
}

ask_global_sources() {
  local f="$1" ans folder
  if ! grep -q '^\[obsidian\]' "$f"; then
    printf 'obsidian vault 的絕對路徑（直接 Enter 跳過）：'
    read -r ans
    if [ -n "$ans" ]; then
      printf 'vault 裡當收件夾的子資料夾（例 01-Projects/inbox）：'
      read -r folder
      if [ -z "$folder" ]; then
        say "init --global: 沒給子資料夾，obsidian 沒登記（整個 vault 不當收件夾）"
      else
        case "$ans$folder" in
          *[[:cntrl:]]*)
            warn "init --global: vault 或子資料夾含控制字元（可能是打字時按了方向鍵），obsidian 沒登記；重跑 opsx init --global 再答一次" ;;
          *)
            printf '\n[obsidian]\nvault = "%s"\nfolder = "%s"\n' "$(toml_escape "$ans")" "$(toml_escape "$folder")" >> "$f"
            say "init --global: obsidian 已登記"
            # 照原樣寫入，不替使用者解讀路徑；拖進終端機的路徑帶的 \ 會原樣留著，在這裡就讓人看到
            [ -d "$ans/$folder" ] || warn "init --global: $ans/$folder 現在不是資料夾，同步時會記錯；路徑裡的 \\ 不會被當成跳脫，要改就編 $f" ;;
        esac
      fi
    fi
  fi
}

# TOML basic string 裡的 \ 與 " 要跳脫，不然含這兩個字元的路徑會寫出解析不了的 sources.toml
toml_escape() { # <text>
  local s="${1//\\/\\\\}"
  printf '%s' "${s//\"/\\\"}"
}

write_if_missing() { # <file> <content>
  if [ -f "$1" ]; then say "init --global: $(basename "$1") 已有"; else printf '%s' "$2" > "$1"; say "init --global: 建 $1"; fi
}

# ---------- repo 層 ----------
init_repo() {
  local top; top="$(git_toplevel)"
  [ -n "$top" ] || die "這裡不是 git repo（沒有 .git）。到 repo 根目錄再跑。"
  [ "$(git_worktree_top)" = "$(pwd -P)" ] || die "請在 repo 根目錄跑（linked worktree 的根也可以，openspec/ 會放在主 repo）：$top"
  command -v openspec >/dev/null || die "找不到 openspec CLI（npm i -g @fission-ai/openspec）"
  ensure_dir "$OPSX_STATE_DIR"
  refuse_broad_writable "$top"
  [ -f "$OPSX_STATE_DIR/sources.toml" ] || printf '# opsx 同步來源\n' > "$OPSX_STATE_DIR/sources.toml"
  [ -f "$OPSX_STATE_DIR/workspaces.toml" ] || printf '# repo ↔ herdr workspace\n[repos]\n' > "$OPSX_STATE_DIR/workspaces.toml"
  # design D9：沙盒外第一次跑 opsx init（不只 --global）就把 state 目錄的舊 grants.toml 搬進受保護位置
  local moved; moved="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/authz.py" migrate "$OPSX_STATE_DIR")" || die "init: 搬舊 grants.toml 失敗"
  [ -z "$moved" ] || say "$moved"

  local name; name="$(basename "$top")"

  if [ -d "$top/openspec" ]; then
    say "init: openspec/ 已有"
  else
    openspec init --tools none "$top" >/dev/null
    say "init: openspec init 完成（--tools none，skill 由 opsx plugin 提供）"
  fi

  install_schema "$top"

  # openspec/ 不進 git：寫共用的 .git/info/exclude，不動 .gitignore
  local common; common="$(git_common_dir)"
  ensure_dir "$common/info"
  if grep -qxF 'openspec/' "$common/info/exclude" 2>/dev/null; then
    say "init: .git/info/exclude 已有 openspec/"
  else
    append_line_once "$common/info/exclude" 'openspec/'
    say "init: openspec/ 寫進 $common/info/exclude"
  fi

  # git 端 commit 閘門：git 2.54 以下只跑 hooks 目錄裡的 hook 檔，所以裝檔案；
  # 位置已屬於別人（如 husky）時才改寫 git 設定 hook.opsx.*。git 用 shell 跑 command，路徑要包引號
  # hook 檔含本機絕對路徑，只放進 .git 底下：放在工作區會被 commit 給別人，放在全域目錄會改到每個 repo
  # 相對路徑的 core.hooksPath 由 git 在每個 worktree 各自解析，從這裡算出的位置對 linked worktree 不成立，所以不算
  local hook_cmd="bash '$OPSX_ROOT/hooks/git-prepare-commit-msg.sh'"
  local hooks_dir=""
  case "$(git -C "$top" config --get core.hooksPath)" in
    ""|/*|"~"*) hooks_dir="$(git -C "$top" rev-parse --path-format=absolute --git-path hooks)" ;;
  esac
  local slot="$hooks_dir/prepare-commit-msg"
  local taken="$slot 已被別的 hook 佔住，或 hooks 目錄不在 $common 底下"
  [ -n "$hooks_dir" ] || taken="core.hooksPath 是相對路徑，每個 worktree 各自解析"
  local content; content="$(printf '#!/bin/sh\n# opsx git-prepare-commit-msg\nexec %s "$@"' "$hook_cmd")"
  # symlink（含懸空的）也算被佔：寫進去會落到它指的地方
  if [ -z "$hooks_dir" ] || [ "${hooks_dir#"$common"/}" = "$hooks_dir" ] || [ -L "$slot" ] \
    || { [ -e "$slot" ] && ! grep -qxF '# opsx git-prepare-commit-msg' "$slot"; }; then
    # 只看 local：全域或 system 有同值時不歸這個 repo 管，可能隨時被拿掉
    if [ "$(git -C "$top" config --local --get hook.opsx.event)" = prepare-commit-msg ] && [ "$(git -C "$top" config --local --get hook.opsx.command)" = "$hook_cmd" ]; then
      say "init: hook.opsx 已有"
    else
      git -C "$top" config hook.opsx.event prepare-commit-msg
      git -C "$top" config hook.opsx.command "$hook_cmd"
      say "init: git 端 commit 閘門寫進 git 設定（hook.opsx.event、hook.opsx.command）"
    fi
    warn "init: ${taken}，閘門改寫進 git 設定 hook.opsx.*；git 2.54 以下不會跑"
  else
    mkdir -p "$hooks_dir" 2>/dev/null || die "init: 建不了 git hooks 目錄 ${hooks_dir}"
    if [ -e "$slot" ] && [ "$(cat "$slot")" = "$content" ]; then
      say "init: git 端 commit 閘門已有（${slot}）"
      if [ ! -x "$slot" ]; then
        chmod +x "$slot" || die "init: 補不上 git 端 commit 閘門 hook 檔的執行權限 ${slot}"
        say "init: 補上 $slot 的執行權限"
      fi
    else
      # 2>/dev/null 要放在 > 前面，重導向本身失敗時的 bash 錯誤才會被吞掉，只留 die 的訊息
      printf '%s\n' "$content" 2>/dev/null > "$slot" || die "init: 寫不進 git 端 commit 閘門 hook 檔 ${slot}（沒有寫入權限）"
      chmod +x "$slot" || die "init: 寫不進 git 端 commit 閘門 hook 檔 ${slot}（chmod +x 失敗）"
      say "init: git 端 commit 閘門裝進 $slot"
    fi
    # 只動 local 的這兩個 key：全域的 hook.opsx 不歸這個 repo 管，同一節裡使用者自己的 key 也留著
    local key
    for key in event command; do
      if [ -n "$(git -C "$top" config --local --get-all "hook.opsx.$key")" ]; then
        git -C "$top" config --local --unset-all "hook.opsx.$key"
        say "init: 移除舊的 git 設定 hook.opsx.${key}（閘門改由 hook 檔負責）"
      fi
    done
    if [ -n "$(git -C "$top" config --get-all hook.opsx.event)" ]; then
      warn "init: 別的層級（全域或 system）還有 hook.opsx 設定，git 2.54 以上閘門會跑兩次；用 git config --show-origin --get-regexp '^hook\\.opsx\\.' 查來源後自己刪"
    fi
  fi

  register_source "$top" "$name"
  [ -n "$(branch_user "$top")" ] || warn "init: 分支尾巴沒有名字：OPSX_USER 沒設，git config user.name 是空的或占位字，opsx dispatch 開不了分支。設 OPSX_USER，或在這個 repo git config user.name"
  register_orca "$top" "$name"
  merge_claude_settings "$OPSX_PY" --add-dir "$top"
  warn_untrusted "$top"
  register_workspace "$name"
}

# fork 與 head 插入只做一次；範本與 specs 區塊每次都用插件版覆寫，插件更新後重跑 init 就會帶進 repo
install_schema() { # <top>
  local top="$1" dst="$1/openspec/schemas/opsx" overlay="$OPSX_ROOT/schemas/opsx"
  if [ -f "$dst/schema.yaml" ] && grep -q '^  - id: grill' "$dst/schema.yaml"; then
    say "init: schema opsx 已裝"
  else
    if [ ! -f "$dst/schema.yaml" ]; then
      ( cd "$top" && openspec schema fork spec-driven opsx >/dev/null )
    fi
    patch_schema "$dst/schema.yaml" "$overlay/artifacts-head.yaml"
    say "init: schema opsx 裝好（fork spec-driven + inbox / explore / grill）"
  fi
  # openspec/ 不進 git，覆寫前留一份；換區塊或驗證失敗就還原，已裝好的 repo 不會停在壞掉的 schema
  local bak; bak="$(mktemp -d "${TMPDIR:-/tmp}/opsx-schema.XXXXXX")"
  cp -R "$dst/templates" "$dst/schema.yaml" "$bak/"
  if ! refresh_schema "$top" "$dst" "$overlay"; then
    rm -rf "$dst/templates"; cp -R "$bak/templates" "$dst/templates"; cp "$bak/schema.yaml" "$dst/schema.yaml"
    rm -rf "$bak"
    die "init: 把 specs 區塊換成 $overlay/artifacts-specs.yaml 之後 schema opsx 驗證失敗（上面是原因），$dst/schema.yaml 與 templates/ 已還原"
  fi
  rm -rf "$bak"
  say "init: spec 範本與 specs instruction 更新為插件版"
}

refresh_schema() { # <top> <dst> <overlay>
  cp "$3/templates/"*.md "$2/templates/" \
    && specs_block "$2/schema.yaml" "$3/artifacts-specs.yaml" \
    && ( cd "$1" && openspec schema validate opsx >/dev/null )
}

# schema.yaml 的 specs 區塊：從 "  - id: specs" 起，連續縮排 4 格以上或空白的行，不含結尾的空行；
# 下一個 artifact 或任何頂層 key（例如 apply:）都在區塊外。
# 只給 <schema.yaml> 就印出區塊；多給 <new> 就把區塊換成那個檔的內容，寫 tmp 再換名。找不到區塊就失敗並點名檔案。
specs_block() { # <schema.yaml> [<new>]
  "$OPSX_PY" -I - "$@" <<'PY'
import os, re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
m = re.search(r'^  - id: specs\n(?:(?:    .*)?\n)*', s, re.M)
if not m: sys.exit(f"schema.yaml 沒有 '  - id: specs'：{p}")
end = m.start() + len(m.group(0).rstrip('\n')) + 1
if len(sys.argv) == 2: sys.stdout.write(s[m.start():end]); sys.exit()
new = open(sys.argv[2], encoding='utf-8').read()
open(p + '.tmp', 'w', encoding='utf-8').write(s[:m.start()] + new + s[end:])
os.replace(p + '.tmp', p)
PY
}

# 在 fork 出來的 schema.yaml 的 artifacts: 後面插入我們的三個 artifact；proposal 改成 requires explore。
# 純文字插入，不靠 yaml 函式庫；插完交給 openspec schema validate 把關。
patch_schema() { # <schema.yaml> <head.yaml>
  local f="$1" head="$2" tmp="$1.tmp"
  grep -q '^artifacts:' "$f" || die "schema.yaml 沒有 artifacts: 行：$f"
  awk -v head="$head" '
    /^artifacts:/ && !done { print; while ((getline line < head) > 0) print line; done=1; next }
    { print }
  ' "$f" > "$tmp"
  # proposal 改成 requires explore
  "$OPSX_PY" -I - "$tmp" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p,encoding='utf-8').read()
m=re.search(r'(  - id: proposal\n(?:(?!  - id: ).*\n)*?)    requires: \[\]\n', s)
if not m: sys.exit("proposal artifact 的 requires: [] 找不到")
s=s[:m.start()]+m.group(1)+'    requires:\n      - explore\n'+s[m.end():]
s=s.replace('description: Default OpenSpec workflow - proposal → specs → design → tasks','description: opsx workflow - inbox → explore → (grill) → proposal → specs → design → tasks',1)
open(p,'w',encoding='utf-8').write(s)
PY
  mv "$tmp" "$f"
}

register_source() { # <top> <name>
  local top="$1" name="$2" f="$OPSX_STATE_DIR/sources.toml" url kind project
  if grep -qF "path = \"$top\"" "$f"; then say "init: sources.toml 已有 $name"; return; fi
  # 卡與 dispatch.json 都用 repo 名當鍵，同名的第二個位置登記進去，兩邊的卡會混在一起
  local other
  # 同名條目的 path 是空白也算已有：印「有:<path>」，沒有同名印空字串
  other="$("$OPSX_PY" -I -c 'import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
print(next(("有:" + s.get("path", "") for s in d.get("source", []) if s.get("repo") == sys.argv[2]), ""))' "$f" "$name")" || die "init: 讀不懂 ${f}（上面是原因）"
  if [ -n "$other" ]; then
    other="${other#有:}"
    warn "init: sources.toml 已有同名的 ${name}，登記在 ${other:-（path 空白）}；這個位置 ${top} 不登記。要換位置先改 ${f}"; return
  fi
  # Acmecorp-AI / Infrastructure 的 origin 是 GitHub 鏡像，MR 在名為 gitlab 的 remote；有它就以它為準
  url="$(git -C "$top" remote get-url gitlab 2>/dev/null || true)"
  [ -z "$url" ] && url="$(git -C "$top" remote get-url origin 2>/dev/null || true)"
  if [ -z "$url" ]; then say "init: 這個 repo 沒有 remote，sources.toml 不登記（之後加了 remote 再跑一次）"; return; fi
  case "$url" in
    *gitlab*) kind=gitlab ;;
    *github.com*) kind=github ;;
    *) say "init: remote 不是 gitlab / github（${url}），sources.toml 不登記"; return ;;
  esac
  project="$(printf '%s' "$url" | sed -E 's#^(git@|https?://)[^:/]+[:/]##; s#/$##; s#\.git$##')"
  printf '\n[[source]]\nkind = "%s"\nrepo = "%s"\nproject = "%s"\npath = "%s"\n' "$kind" "$name" "$project" "$top" >> "$f"
  # gitlab 來源要自己填 GitLab 帳號名：opsx 不用 @me（它要打 /user，token 沒有 User: Read 會 403），沒填時 opsx sync 會報錯
  [ "$kind" != gitlab ] || printf '# assignee = "<GitLab 帳號名>"   # 取消註解並填上，opsx sync 用它篩指派給你的 issue\n' >> "$f"
  say "init: sources.toml +$kind:$project"
}

# Orca 側欄只列登記過的 repo。卡的 worktree 在 Orca 的內建來源 .claude/worktrees/*，那個來源預設隱藏、CLI 改不到，
# 所以登記之後只能提醒使用者在 Orca UI 打開；不碰 --external-worktree-visibility，免得別的 session 的暫存 worktree 也秀進側欄。
# Orca 叫不到（沒開、在 Claude 沙盒內 EPERM）只 warn，init 照樣成功。
register_orca() { # <top> <name>
  local top="$1" name="$2" out found err
  if ! command -v orca >/dev/null 2>&1; then say "init: 沒有 orca，Orca 登記略過"; return; fi
  err="$(mktemp "${TMPDIR:-/tmp}/opsx-orca.XXXXXX")"
  # JSON 只在 stdout；Orca 的 Electron 殼每次都在 stderr 印 codesign 訊息
  if ! out="$(orca repo list --json 2>"$err")"; then orca_unreachable "repo list" "$out" "$err"; return; fi
  if ! found="$(orca_has_repo "$top" "$out" 2>&1)"; then orca_unreachable "repo list" "$found" "$err"; return; fi
  if [ "$found" = yes ]; then say "init: Orca 已有 $name"
  elif out="$(orca repo add --path "$top" --json 2>"$err")"; then say "init: Orca 登記 ${name}（orca repo add --path ${top}）"
  else orca_unreachable "repo add" "$out" "$err"; return; fi
  rm -f "$err"
  say "init: 卡的 worktree 要在 Orca 側欄看得到，請在 Orca 側欄把 .claude/worktrees/* 來源設成顯示（設一次就好，也可以設成全域預設）"
}

orca_unreachable() { # <子指令> <stdout> <stderr 檔>
  local msg="$2 $(cat "$3")"
  rm -f "$3"
  warn "Orca 登記沒做：orca $1 失敗（${msg//$'\n'/ }）。Orca 開著時在一般 terminal（不是 Claude 沙盒內）重跑 opsx init"
}

# 印 yes / no：orca repo list --json 的 result.repos 有沒有 path 等於 <top> 的項目；欄位不在就失敗並點名
orca_has_repo() { # <top> <repo list 的 JSON>
  "$OPSX_PY" -I - "$1" "$2" <<'PY'
import json, sys
top, raw = sys.argv[1], sys.argv[2]
try:
    d = json.loads(raw)
except json.JSONDecodeError as e:
    sys.exit(f"orca repo list --json 的輸出不是 JSON（{e}）：{raw}")
result = d["result"] if isinstance(d, dict) and "result" in d else None
if not isinstance(result, dict) or not isinstance(result.get("repos"), list):
    sys.exit(f"orca repo list --json 沒有 result.repos：{raw}")
for r in result["repos"]:
    if not isinstance(r, dict) or "path" not in r:
        sys.exit(f"orca repo list --json 的 result.repos[] 有項目沒有 path：{raw}")
print("yes" if any(r["path"] == top for r in result["repos"]) else "no")
PY
}

register_workspace() { # <name>
  local name="$1" f="$OPSX_STATE_DIR/workspaces.toml" ans
  grep -q '^\[repos\]' "$f" || printf '\n[repos]\n' >> "$f"
  if grep -qE "^\"?$name\"? *=" "$f"; then say "init: workspaces.toml 已有 $name"; return; fi
  if interactive; then
    printf 'repo %s 掛哪個 herdr workspace？（填 herdr 的 workspace label，`herdr workspace list` 看得到；直接 Enter 跳過）：' "$name"
    read -r ans
    if [ -n "$ans" ]; then
      printf '"%s" = "%s"\n' "$name" "$ans" >> "$f"
      say "init: workspaces.toml $name → $ans"
      return
    fi
  fi
  say "init: workspace 沒掛（指派時會自動記，或改 ${f}）"
}
