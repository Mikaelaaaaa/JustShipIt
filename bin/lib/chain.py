"""opsx chain 的判斷：父卡合併後，workplan 裡哪幾張子卡可以接著做。

用法：$OPSX_PY -I chain.py children <top> <repo> <父卡 slug> <dispatch.json>
印一行 `skip\t<原因>`（不接），或每張可接的子卡一行 `child\t<slug>\t<branch>\t<kind>`。
$OPSX_PY -I chain.py continue <dispatch.json>：單一子卡接手（register_continue），印父卡原本的 herdr 名和 mode。
$OPSX_PY -I chain.py fan-out <dispatch.json>：寫代管條目（register_fan_out），印父卡原本的 mode。
specs/opsx-chain/spec.md「找出可以續接的子卡」。
"""
from __future__ import annotations

import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jsonfile  # noqa: E402
import priority  # noqa: E402

AGENT_NAME = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")


def _scalar(v: str):
    v = v.strip()
    if v.startswith("[") and v.endswith("]"):
        return [_scalar(x) for x in v[1:-1].split(",") if x.strip()]
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        return v[1:-1]
    return v


def _lines(path: str) -> list:
    out = []
    with open(path, encoding="utf-8") as f:
        for raw in f:
            s = raw.rstrip("\n")
            if not s.strip() or s.lstrip().startswith("#"):
                continue
            if '"' not in s and "'" not in s:
                s = re.sub(r"\s+#.*$", "", s)
            out.append([len(s) - len(s.lstrip(" ")), s.strip()])
    return out


def _block(lines: list, i: int, ind: int):
    """從 lines[i] 起解析縮排為 ind 的 block（mapping 或 `- ` 開頭的 list），回 (值, 下一行的 index)。"""
    if lines[i][1].startswith("- "):
        items = []
        while i < len(lines) and lines[i][0] == ind and lines[i][1].startswith("- "):
            body = lines[i][1][2:]
            if ":" not in body:
                items.append(_scalar(body)); i += 1; continue
            lines[i] = [ind + 2, body]   # "- k: v" 是縮排 ind+2 的 mapping 的第一行
            val, i = _block(lines, i, ind + 2)
            items.append(val)
        return items, i
    m = {}
    while i < len(lines) and lines[i][0] == ind and not lines[i][1].startswith("- "):
        k, _, v = lines[i][1].partition(":")
        i += 1
        if v.strip():
            while i < len(lines) and lines[i][0] > ind:   # 折行的純量：縮排更深的後續行接在值後面
                v += " " + lines[i][1]; i += 1
            m[k.strip()] = _scalar(v)
        elif i < len(lines) and (lines[i][0] > ind or (lines[i][0] == ind and lines[i][1].startswith("- "))):
            m[k.strip()], i = _block(lines, i, lines[i][0])
        else:
            m[k.strip()] = None
    return m, i


def load_workplan(path: str) -> dict:
    """workplan.yaml 用到的 YAML 子集：block mapping、block list、[a, b]、引號字串、# 註解。不依賴 pyyaml。"""
    lines = _lines(path)
    return _block(lines, 0, lines[0][0])[0] if lines else {}


def _kind(card_dir: str) -> str:
    try:
        with open(os.path.join(card_dir, ".openspec.yaml"), encoding="utf-8") as f:
            m = re.search(r"^kind:\s*(\S+)", f.read(), re.M)
    except FileNotFoundError:
        return "dev"
    return m.group(1) if m else "dev"


def find_pr(prs: list, slug: str):
    """slug 是 PR 名（主 change 的殼名）或 PR 底下的 change 名，回它所屬的 PR；workplan 裡沒有回 None。"""
    for pr in prs:
        if pr.get("name") == slug:
            return pr
    for pr in prs:
        if any(c.get("name") == slug for c in pr.get("changes") or []):
            return pr
    return None


def is_archived(top: str, name: str) -> bool:
    """change 目錄不在了，而且 openspec archive 留下了 <日期>-<name>。"""
    changes = os.path.join(top, "openspec", "changes")
    return not os.path.isdir(os.path.join(changes, name)) and bool(glob.glob(os.path.join(changes, "archive", "????-??-??-" + glob.escape(name))))


def archived_declined(top: str, name: str) -> bool:
    """最新一份同名歸檔是被捨棄的（opsx drop 會在 .openspec.yaml 寫 outcome: declined），不是合進 main。"""
    return bool(re.search(r"^outcome:\s*declined\s*$", _archived_yaml(top, name), re.M))


def _archived_yaml(top: str, name: str) -> str:
    """最新一份同名歸檔的 .openspec.yaml；沒歸檔過是空字串。名字收掉過又重做的卡，看最新那份。"""
    dirs = sorted(glob.glob(os.path.join(top, "openspec", "changes", "archive", "????-??-??-" + glob.escape(name))))
    return priority.read_text(os.path.join(dirs[-1], ".openspec.yaml")) if dirs else ""


def followed(top: str, name: str) -> str:
    """併到別張卡的卡（opsx merge-card 寫 merged_into: <目標>）現在由哪張卡做，目標又併到別張就一路跟到底；沒併過回自己。"""
    seen = {name}
    while is_archived(top, name):
        m = re.search(r"^merged_into:\s*(\S+)\s*$", _archived_yaml(top, name), re.M)
        if m is None or m.group(1) in seen:
            break
        name = m.group(1)
        seen.add(name)
    return name


def merged_into_main(top: str, prs: list, name: str) -> bool:
    """waits-on 的卡合進 main 了（dep_state 不是 open）。coordinate 與 collect 共用。"""
    return dep_state(top, prs, name) != "open"


def dep_state(top: str, prs: list, name: str) -> str:
    """依賴（卡名或 PR 名）的狀態：workplan 裡它所屬的 PR 是 merged 回 merged；否則它已歸檔而且不是被捨棄的回 archived；
    都不是（含 workplan 與 archive 都沒有它：卡名寫錯、還沒進 workplan）回 open。併到別張的卡看那張的狀態（followed）。coordinate、collect 與 opsx deps 共用。"""
    pr = find_pr(prs, name)
    if pr is None or pr.get("status") != "merged":   # 已合併的不必翻歸檔目錄，協調者每輪每個依賴都問
        name = followed(top, name)
        pr = find_pr(prs, name)
    if pr is not None and pr.get("status") == "merged":
        return "merged"
    if is_archived(top, name) and not archived_declined(top, name):
        return "archived"
    return "open"


MR_URL = re.compile(r"https?://[^ )]+")


def mr_opened(top: str, prs: list, name: str) -> bool:
    """依賴卡的 report.md `## MR` 段（到下一個 `## ` 標題為止）底下有網址，規則同 mr-update.sh 的 mr_update_url。
    不問 forge：MR 關掉不做時這裡看不出來，要人處理。卡目錄照 card_of 找，PR 不在 workplan 時用名字本身。"""
    name = followed(top, name)
    pr = find_pr(prs, name)
    card = name
    if pr is not None:
        names = [c.get("name") for c in pr.get("changes") or []]
        todo = [c.get("name") for c in pr.get("changes") or [] if c.get("status") != "done"]
        card = card_of(top, pr, todo or names or [pr["name"]])
    try:
        with open(os.path.join(top, "openspec", "changes", card, "report.md"), encoding="utf-8") as f:
            lines = f.read().split("\n")
    except OSError:
        return False
    inside = False
    for line in lines:
        if inside and line.startswith("## "):
            return False
        if inside and MR_URL.search(line):
            return True
        if re.fullmatch(r"## MR\s*", line):
            inside = True
    return False


def dep_status(top: str, prs: list, name: str) -> str:
    """opsx deps 印的狀態：dep_state 是 open 而依賴的 MR 已開時回 mr-open，其餘同 dep_state。"""
    state = dep_state(top, prs, name)
    return "mr-open" if state == "open" and mr_opened(top, prs, name) else state


def dep_met(top: str, prs: list, name: str) -> bool:
    """派工用的「滿足」：合了、歸檔了，或 MR 已開。判斷合進 main 了沒的地方（waits-on、依賴分支清單、成環）照舊用 dep_state。"""
    return dep_status(top, prs, name) != "open"


def unmerged_deps(top: str, slug: str) -> list:
    """卡的 workplan 依賴裡還沒合進 main 的（dep_state 是 open；MR 已開的也算），每個是 (依賴名, 是不是被捨棄)。
    mergeready 的依賴原因用：疊在別張 MR 上的卡，依賴合進 main 之前不能合；被捨棄的依賴永遠不會合，原因要另寫。
    沒有 workplan.yaml 或卡不在 workplan 就是沒有。"""
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    if not os.path.exists(wp_path):
        return []
    features = load_workplan(wp_path).get("features") or []
    prs = [pr for f in features for pr in f.get("prs") or []]
    return [(d, archived_declined(top, followed(top, d))) for d in card_deps(prs, features, slug) if dep_state(top, prs, d) == "open"]


def card_deps(prs: list, features: list, slug: str) -> list:
    """卡的 workplan 依賴：所屬 PR 的 depends-on，接著是所屬 feature 的 depends-on 裡 PR 沒列的，照寫的順序、不重複。
    卡不在 workplan 就是沒有依賴。coordinate 判斷可不可派與 opsx deps 用同一份。"""
    pr = find_pr(prs, slug)
    if pr is None:
        return []
    listed = list(pr.get("depends-on") or [])
    listed += [d for f in features if any(p.get("name") == pr["name"] for p in f.get("prs") or []) for d in f.get("depends-on") or []]
    return list(dict.fromkeys(listed))


def dep_cycle(top: str, prs: list, features: list, slug: str) -> list:
    """從卡出發沿 card_deps 走得到的依賴環，PR 名的路徑、起點重複一次（a → b → a 回 [a, b, a]）；沒有環回 []。
    已合或已歸檔的依賴不往下走：那一段等得到，環卡不住人。workplan 找不到的依賴名也不往下走。"""
    pr = find_pr(prs, slug)
    return [] if pr is None else cycle_from(top, prs, features, pr["name"], [], set())


def cycle_from(top: str, prs: list, features: list, name: str, path: list, done: set) -> list:
    """dep_cycle 的深度優先走訪：path 是目前這條路上的 PR 名，done 是已確定走不到環的 PR 名。"""
    if name in path:
        return path[path.index(name):] + [name]
    if name in done:
        return []
    path.append(name)
    for d in card_deps(prs, features, name):
        dp = find_pr(prs, followed(top, d))
        if dp is None or dep_state(top, prs, d) != "open":
            continue
        found = cycle_from(top, prs, features, dp["name"], path, done)
        if found:
            return found
    path.pop()
    done.add(name)
    return []


def open_dep_branches(top: str, prs: list, features: list, slug: str) -> list:
    """卡沿 card_deps 遞移走到的還沒合的依賴，回它們 PR 的 branch，照走到的順序、不重複。
    已合或已歸檔的依賴不往下走，跟 dep_cycle 同一條。依賴名是 feature 名（不是 PR 名）時換成那個 feature 底下的每個 PR。
    還沒合的依賴在 workplan 找不到 PR 或 PR 沒寫 branch 就 raise：產表範圍少排掉一支分支，邏輯表就會悄悄多出別人的程式。
    被捨棄的依賴不列，也不看它有沒有 branch：它不會再有自己的 PR，程式要留在疊在它上面的卡的表上；它底下還沒合的依賴照樣往下走。"""
    out, seen = [], set()
    todo = list(card_deps(prs, features, slug))
    while todo:
        d = followed(top, todo.pop(0))
        if d in seen or dep_state(top, prs, d) != "open":
            continue
        seen.add(d)
        dp = find_pr(prs, d)
        feature = next((f for f in features if f.get("name") == d), None) if dp is None else None
        if feature is not None:
            todo += [p["name"] for p in feature.get("prs") or []]
            continue
        declined = archived_declined(top, d)
        if declined:
            if dp is not None:
                todo += card_deps(prs, features, dp["name"])
            continue
        if dp is None or not dp.get("branch"):
            raise ValueError("找不到還沒合的依賴 %s 的分支：workplan 沒有它的 PR 或 PR 沒寫 branch；"
                             "名稱寫錯時，改 workplan 裡依賴它的 depends-on" % d)
        if dp["branch"] not in out:
            out.append(dp["branch"])
        todo += card_deps(prs, features, dp["name"])
    return out


def card_of(top: str, pr: dict, todo: list) -> str:
    """PR 對到的卡：PR 名不是自己底下的 change 名、且 openspec/changes/<PR 名>/ 在，就是主殼；
    否則是舊卡（PR 名可能等於第一個 change 名），取第一個還沒 done 的 change。"""
    own = [c.get("name") for c in pr.get("changes") or []]
    if pr["name"] not in own and os.path.isdir(os.path.join(top, "openspec", "changes", pr["name"])):
        return pr["name"]
    return todo[0]   # 一個 PR 一條 branch；同 PR 的其他 change 由接手的 agent 依序做


def counted_prs(top: str, feature: dict, levels: dict) -> int:
    """feature 底下算數的 PR：已合併的，加上卡的等級是 P0／P1 的未合併 PR。P2 與等級算不出來的不算，
    掛進父 feature 的 P2 卡才不會把它變成 session 代管（workplan-attach D5）。levels 是 priority.levels(top) 的結果。
    卡照 card_of 找；change 都 done 了還沒合的 PR，用它全部的 change 找。"""
    n = 0
    for pr in feature.get("prs") or []:
        if pr.get("status") == "merged":
            n += 1
            continue
        names = [c.get("name") for c in pr.get("changes") or []]
        todo = [c.get("name") for c in pr.get("changes") or [] if c.get("status") != "done"]
        got = levels.get(card_of(top, pr, todo or names or [pr.get("name")]), {})
        n += got.get("level") in ("P0", "P1")
    return n


def session_managed(top: str, feature: dict, levels: dict, live: bool) -> bool:
    """feature 由 session 代管：名稱能當 herdr agent 名，且有 depends-on、算數的 PR 有 2 個以上（counted_prs），
    或它的 session 還活著（live，session_live 的結果）。已合的 PR 也算；卡的等級變了，session 還活著時也維持代管，
    session 結束後才照等級重算（workplan-attach D13）。名稱不合法的 feature 開不了 session，照單卡派（feature 的 depends-on 由 feature_waits 擋）。"""
    if not AGENT_NAME.match(feature.get("name") or ""):
        return False
    return live or bool(feature.get("depends-on")) or counted_prs(top, feature, levels) >= 2


def session_live(dispatch: dict, repo: str, feature: str) -> bool:
    """dispatch.json 有這個 feature 的 session 條目 <repo>/@<feature>，而且它還活著。"""
    entry = dispatch.get("%s/@%s" % (repo, feature))
    return bool(entry) and session_alive(entry)


def children(top: str, repo: str, parent: str, dispatch_path: str, feature: str = None) -> list:
    """父卡的條目有 feature（一個 session 代管整個 feature）時，同 feature 的主 change 印 session 行，
    別的 feature、以及由 session 代管的 feature（session_managed），由 coordinate 開 session 派，這裡不接。
    feature 是 coordinate 替單卡（條目沒有 feature）收尾時給的：父卡所屬 feature 的 session 活著，當作父卡條目有這個 feature。
    所屬 feature 的 depends-on 還沒合的 PR 不接。"""
    dispatch = jsonfile.load(dispatch_path)
    me = dispatch.get("%s/%s" % (repo, parent))
    if not me:
        return [("skip", "%s/%s 不在 dispatch.json（人手動開的 pane），不續接" % (repo, parent))]
    if me.get("mode") == "stopped":
        return [("skip", "%s/%s 已經停止，不續接" % (repo, parent))]
    if me.get("handed_to"):
        return [("skip", "%s/%s 已經交接給 %s" % (repo, parent, "、".join(me["handed_to"])))]
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    if not os.path.exists(wp_path):
        return [("skip", "沒有 openspec/workplan.yaml，不知道誰依賴 %s" % parent)]
    features = load_workplan(wp_path).get("features") or []
    prs = [pr for f in features for pr in f.get("prs") or []]
    feature_of = {pr.get("name"): f.get("name") for f in features for pr in f.get("prs") or []}
    mine = find_pr(prs, parent)
    if mine is None:
        split = split_into(top, parent)
        if split:
            # coordinate 的 feature_plan 不派只有 inbox.md 的殼，所以只有 feature 依賴還沒合的才留給它
            return split_next(top, repo, prs, split, dispatch, feature_waits(features, prs))
        return [("skip", "workplan 裡沒有 %s" % parent)]
    session = me.get("feature") or feature
    try:
        lv = priority.levels(top)
    except priority.PriorityError as e:
        return [("skip", "等級算不出來，不自動續接：%s" % e)]
    gated = {f.get("name") for f in features if session_managed(top, f, lv, session_live(dispatch, repo, f.get("name")))}
    waits = feature_waits(features, prs)
    status = {pr.get("name"): pr.get("status") for pr in prs}
    out = []
    for pr in prs:
        deps = pr.get("depends-on") or []
        if mine.get("name") not in deps or pr.get("status") == "merged" or pr.get("name") in waits:
            continue
        owner = feature_of.get(pr.get("name"))
        if (session or owner in gated) and owner != session:
            continue
        if any(status.get(dep) != "merged" for dep in deps):
            continue
        todo = [c.get("name") for c in pr.get("changes") or [] if c.get("status") != "done"]
        if not todo:
            continue
        slug = card_of(top, pr, todo)
        card = os.path.join(top, "openspec", "changes", slug)
        if not os.path.exists(os.path.join(card, "tasks.md")):
            continue
        entry = dispatch.get("%s/%s" % (repo, slug))
        if entry and entry.get("mode") != "stopped":
            continue
        if not pr.get("branch"):
            sys.exit("chain: workplan 的 PR「%s」沒有 branch，續接不知道要開哪條 branch；在 workplan 補上 branch" % pr.get("name"))
        out.append(("session" if session else "child", slug, pr["branch"], _kind(card)))
    if not out:
        return [("skip", "沒有可以接的子卡")]
    return _by_level(top, out)


def split_into(top: str, card: str, field: str = "split_into") -> list:
    """卡 inbox.md frontmatter 的 split_into（或 field 指的 split_off），照寫的順序。空值、[]、""、''、~、null 算沒拆，跟 stage.sh 的 st_split_into 一致。"""
    fm, _ = priority.frontmatter(priority.read_text(os.path.join(top, "openspec", "changes", card, "inbox.md")))
    v = re.sub(r"(^|\s+)#.*$", "", fm.get(field) or "")
    if v in ("~", "null"):
        return []
    if v.startswith("[") and v.endswith("]"):
        v = v[1:-1]
    return [s for s in (priority.unquote(x.strip()) for x in v.split(",")) if s]


def feature_waits(features: list, prs: list) -> dict:
    """PR 名對到它所屬 feature 還沒合的 depends-on；feature 的依賴都合了就不列。"""
    status = {pr.get("name"): pr.get("status") for pr in prs}
    out = {}
    for f in features:
        deps = [d for d in f.get("depends-on") or [] if status.get(d) != "merged"]
        if deps:
            out.update({pr.get("name"): deps for pr in f.get("prs") or []})
    return out


def unclaimed(top: str, repo: str, card: str, dispatch_path: str) -> list:
    """被拆的原卡 split_into 與 split_off 裡沒人接的主 change：PR 沒合、沒有活的條目、沒有 tasks.md（有的話 coordinate 會派）。
    每張回 (名字, 還沒合的依賴)，PR 層的依賴在前、feature 層的在後。
    已歸檔（含被捨棄）的與 workplan 裡已合的一律不列。名字是 PR 名或 PR 底下的 change 名都算在 workplan，換成那個 PR 處理：輸出、活條目、依賴都用 PR 名，同一個 PR 只列一次；tasks.md 看名字、PR 名與 PR 底下每個 change 名的殼，有一個就算有人接。
    其餘沒有卡目錄的算 split_into／split_off 寫錯、exit。卡目錄只認頂層 openspec/changes/<名字>/；在 workplan 的，名字、PR 名、PR 底下任一 change 名有殼就算有：舊卡的 PR 名本來就沒有自己的殼，子 change 的子殼則在所屬 PR 的主殼底下。
    不在 workplan（或沒有 workplan.yaml）的照列、依賴欄空、stderr 警告。"""
    split = list(dict.fromkeys(split_into(top, card) + split_into(top, card, "split_off")))
    if not split:
        return []
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    dispatch = jsonfile.load(dispatch_path)
    features = (load_workplan(wp_path).get("features") or []) if os.path.exists(wp_path) else []
    prs = [pr for f in features for pr in f.get("prs") or []]
    status = {pr.get("name"): pr.get("status") for pr in prs}
    waits = feature_waits(features, prs)
    out = []
    seen = set()
    for name in split:
        if is_archived(top, name):
            continue
        pr = find_pr(prs, name)
        shells = [name]
        if pr is not None:
            if pr.get("status") == "merged" or is_archived(top, pr.get("name")):
                continue
            shells += [pr.get("name")] + [c.get("name") for c in pr.get("changes") or []]
        if not any(os.path.isdir(os.path.join(top, "openspec", "changes", s)) for s in shells):
            sys.exit("chain: split_into／split_off 的 %s 沒有卡目錄、也沒歸檔，先修 %s 的 split_into／split_off" % (name, card))
        if pr is not None:
            name = pr.get("name")
            if name in seen:
                continue
            seen.add(name)
        entry = dispatch.get("%s/%s" % (repo, name))
        if entry and session_alive(entry):
            continue
        if any(os.path.exists(os.path.join(top, "openspec", "changes", s, "tasks.md")) for s in shells):
            continue
        if pr is None:
            print("workplan 沒有 %s，依賴不明" % name, file=sys.stderr)
            out.append((name, ""))
            continue
        deps = [d for d in pr.get("depends-on") or [] if status.get(d) != "merged"]
        out.append((name, ",".join(deps + [d for d in waits.get(name, []) if d not in deps])))
    return out


def split_next(top: str, repo: str, prs: list, split: list, dispatch: dict, gated_prs: dict) -> list:
    """被拆的原卡只接一張：split_into 順序裡第一個 PR 沒合、依賴都合了、沒有活的條目、不是 P2 的主 change。
    剛拆出來的殼只有 inbox.md，所以不看 tasks.md。gated_prs 是所屬 feature 還有依賴沒合的 PR，交給 coordinate。"""
    status = {pr.get("name"): pr.get("status") for pr in prs}
    rows = []
    for name in split:
        pr = next((p for p in prs if p.get("name") == name), None)
        if pr is None or pr.get("status") == "merged" or name in gated_prs:
            continue
        if any(status.get(dep) != "merged" for dep in pr.get("depends-on") or []):
            continue
        entry = dispatch.get("%s/%s" % (repo, name))
        if entry and entry.get("mode") != "stopped":
            continue
        if not pr.get("branch"):
            sys.exit("chain: workplan 的 PR「%s」沒有 branch，續接不知道要開哪條 branch；在 workplan 補上 branch" % name)
        rows.append(("child", name, pr["branch"], _kind(os.path.join(top, "openspec", "changes", name))))
    if not rows:
        return [("skip", "split_into（%s）裡沒有可以接的主 change" % "、".join(split))]
    kept = _by_level(top, rows)
    if kept[0][0] == "skip":
        return kept
    ok = {row[1] for row in kept}
    return [next(row for row in rows if row[1] in ok)]


def _by_level(top: str, rows: list) -> list:
    """可接的子卡濾掉 P2 與等級算不出來的，其餘照等級排（同等級保留 workplan 順序）。"""
    try:
        lv = priority.levels(top)
    except priority.PriorityError as e:
        return [("skip", "等級算不出來，不自動續接：%s" % e)]
    keep, held = [], []
    for i, row in enumerate(rows):
        got = lv[row[1]]
        if "error" in got:
            held.append("%s 等級算不出來（%s）" % (row[1], got["error"]))
        elif got["level"] == "P2":
            held.append("%s 是 P2（%s）" % (row[1], got["reason"]))
        else:
            keep.append((priority.LEVELS.index(got["level"]), i, row))
    if not keep:
        return [("skip", "可接的子卡都是 P2 或等級算不出來，不自動續接：%s" % "；".join(held))]
    return [row for _, _, row in sorted(keep)]


def feature_plan(top: str, feature: str) -> list:
    """opsx dispatch --feature：feature 底下現在能開工的主 change，(卡名, branch, kind) 依 workplan 順序。
    能開工 = PR 沒合、depends-on 都滿足（dep_met：合了、歸檔了或 MR 已開）、還有沒 done 的 change、卡有 tasks.md、卡的等級算得出來（P2 也開工，排序由呼叫端的 --only 決定）。
    沒有這個 feature 或一個都不能開工就 exit。"""
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    features = load_workplan(wp_path).get("features") if os.path.exists(wp_path) else []
    hit = [f for f in features or [] if f.get("name") == feature]
    if not hit:
        sys.exit("dispatch: workplan 沒有 feature「%s」" % feature)
    try:
        lv = priority.levels(top)
    except priority.PriorityError as e:
        sys.exit("dispatch: 等級算不出來，feature「%s」不開工：%s" % (feature, e))
    prs = [pr for f in features for pr in f.get("prs") or []]
    out = []
    for pr in hit[0].get("prs") or []:
        if pr.get("status") == "merged" or not all(dep_met(top, prs, d) for d in pr.get("depends-on") or []):
            continue
        todo = [c.get("name") for c in pr.get("changes") or [] if c.get("status") != "done"]
        if not todo:
            continue
        slug = card_of(top, pr, todo)
        card = os.path.join(top, "openspec", "changes", slug)
        if not os.path.exists(os.path.join(card, "tasks.md")):
            continue
        if lv.get(slug, {}).get("level") not in priority.LEVELS:
            continue
        if not pr.get("branch"):
            sys.exit("dispatch: workplan 的 PR「%s」沒有 branch" % pr.get("name"))
        out.append((slug, pr["branch"], _kind(card)))
    if not out:
        sys.exit("dispatch: feature「%s」現在沒有能開工的主 change（都合了、依賴沒合、還沒 propose，或等級算不出來）" % feature)
    return out


def session_siblings(top: str, repo: str, slug: str, dispatch: dict) -> list:
    """<slug> 的條目帶 feature 時，同 feature 還活著的其他成員（session_members 去掉自己）；不是 session 代管回空。coordinate 用。"""
    feature = (dispatch.get("%s/%s" % (repo, slug)) or {}).get("feature")
    if not feature:
        return []
    return [c for c in session_members(top, repo, feature, dispatch) if c != slug]


def session_members(top: str, repo: str, feature: str, dispatch: dict) -> list:
    """同 repo、feature 是 <feature>、沒停掉、卡還沒歸檔的卡，依 workplan 的 PR 順序。opsx next 與 session_siblings 共用。
    session 共用時歸檔的卡條目不一定標 stopped，所以用卡的資料夾還在不在判斷。"""
    cards = [k.split("/", 1)[1] for k, v in dispatch.items()
             if k.startswith(repo + "/") and not k.startswith(repo + "/@") and v.get("feature") == feature and v.get("mode") != "stopped"
             and os.path.isdir(os.path.join(top, "openspec", "changes", k.split("/", 1)[1]))]   # 已歸檔的卡不算
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    prs = [pr for f in load_workplan(wp_path).get("features") or [] for pr in f.get("prs") or []] if os.path.exists(wp_path) else []
    order = [pr.get("name") for pr in prs]
    rank = {}
    for c in cards:
        pr = find_pr(prs, c)
        rank[c] = order.index(pr["name"]) if pr else len(order)   # workplan 裡沒有的排最後
    return sorted(cards, key=rank.__getitem__)


def session_alive(entry: dict) -> bool:
    """session 條目還代表一個活的 pane：沒停、pane 沒被 opsx stop 關掉、沒被 reap 收掉（reap 只記 reaped_at，不改 mode）、
    沒被 opsx release 放掉（propose 完放掉的 pane 等 reap 收）。"""
    return (entry.get("mode") != "stopped" and not entry.get("pane_closed_at") and not entry.get("reaped_at")
            and not entry.get("released_at"))


def in_worktree(agent: dict, worktree: str) -> bool:
    """herdr agent 的 cwd 或 foreground_cwd 是 worktree 或在它底下，兩邊都 realpath。"""
    root = os.path.realpath(worktree)
    cwds = [os.path.realpath(agent[k]) for k in ("cwd", "foreground_cwd") if agent.get(k)]
    return any(p == root or p.startswith(root + "/") for p in cwds)


def released_waiting(entry: dict) -> bool:
    """opsx release 放掉了、pane 還沒收（沒有 pane_closed_at 也沒有 reaped_at）：pane 還在同一棵 worktree 上，不能再派。"""
    return bool(entry.get("released_at")) and not (entry.get("pane_closed_at") or entry.get("reaped_at"))


def released_done(entry: dict) -> bool:
    """opsx release 放掉了、pane 也收了：可以重派，也不再佔著分支。"""
    return bool(entry.get("released_at")) and bool(entry.get("pane_closed_at") or entry.get("reaped_at"))


def human_stopped(entry, feature: str) -> bool:
    """這個 session 的成員條目被人停了。單卡派過再停掉的舊條目（沒有 via @<feature>）不算：它不是這個 session 的成員。"""
    return bool(entry) and entry.get("mode") == "stopped" and entry.get("via") == "@" + feature


def sub_deps(top: str, main: str, sub: str) -> list:
    """opsx stack：主 change <main> 的 PR 底下子 change <sub> 的 depends-on 裡同 PR 的子 change，留給 stack.sh 查主殼 tasks.md。
    其餘名字是外部卡，dep_state 是 merged 或 archived 才算滿足；MR 開了沒合也不算，因為子 change 層的外部依賴不會 merge 進 PR 分支。
    有外部卡沒滿足，或 workplan 沒有這個 PR 或子 change，就 exit。"""
    wp_path = os.path.join(top, "openspec", "workplan.yaml")
    prs = [pr for f in load_workplan(wp_path).get("features") or [] for pr in f.get("prs") or []] if os.path.exists(wp_path) else []
    pr = next((p for p in prs if p.get("name") == main), None)
    if pr is None:
        sys.exit("stack: workplan 沒有主 change（PR）「%s」" % main)
    hit = [c for c in pr.get("changes") or [] if c.get("name") == sub]
    if not hit:
        sys.exit("stack: workplan 的 PR「%s」底下沒有子 change「%s」" % (main, sub))
    siblings = {c.get("name") for c in pr.get("changes") or []}
    deps = hit[0].get("depends-on") or []
    waiting = [d for d in deps if d not in siblings and dep_state(top, prs, d) == "open"]
    if waiting:
        sys.exit("\n".join("stack: %s 依賴的外部卡 %s 還沒合進 main%s" % (sub, d, "" if _known_card(top, prs, d) else "；workplan 與 archive 都沒有它，檢查卡名")
                           for d in waiting))
    return [d for d in deps if d in siblings]


def _known_card(top: str, prs: list, name: str) -> bool:
    """workplan、openspec/changes/ 或 archive 裡有這個名字；三處都沒有多半是卡名寫錯（dep_state 對它也回 open）。"""
    changes = os.path.join(top, "openspec", "changes")
    return (find_pr(prs, name) is not None or os.path.isdir(os.path.join(changes, name))
            or bool(glob.glob(os.path.join(changes, "archive", "????-??-??-" + glob.escape(name)))))


def _child_entry(me: dict, slug: str, branch: str, kind: str, model: str, mode: str, worktree, now: str) -> dict:
    entry = {"workspace": me.get("workspace"), "workspace_id": me.get("workspace_id"), "tab": me.get("tab"), "pane": me.get("pane"),
             "agent": me.get("agent"), "model": model, "mode": mode, "kind": kind, "worktree": worktree, "branch": branch,
             "grants": [], "once": [], "started_at": now, "drive_pid": None}
    # 子卡跑在父卡（或 session）同一個 claude session 裡，帳號相同；relaunch 憑它決定能不能 --resume
    if me.get("account"):
        entry["account"] = me["account"]
    return entry


def register_continue(d: dict) -> None:
    """jsonfile.update 的 mutate：單一子卡接手父卡的 pane。父卡的 herdr agent 會被改名成子卡，herdr_name 跟著改。"""
    e = os.environ
    me = d[e["OPSX_KEY"]]
    repo = e["OPSX_KEY"].split("/", 1)[0]
    slug, branch, kind, model = e["OPSX_PLAN"].split("\t")
    entry = _child_entry(me, slug, branch, kind, model, me.get("mode"), e["OPSX_WT"], e["OPSX_AT"])
    entry["herdr_name"] = slug
    d["%s/%s" % (repo, slug)] = entry
    me["handed_to"] = [slug]
    me["handed_at"] = e["OPSX_AT"]
    me["herdr_name"] = slug


def register_session(d: dict) -> None:
    """jsonfile.update 的 mutate：feature session 接下一個主 change。pane 層的欄位取自 session 條目 <repo>/@<feature>，
    herdr 名、feature、mode 沿用父主 change 的條目，父主 change 不記交接。"""
    e = os.environ
    me = d[e["OPSX_KEY"]]
    repo = e["OPSX_KEY"].split("/", 1)[0]
    session_key = "%s/@%s" % (repo, me["feature"])
    if session_key not in d:
        sys.exit("chain: %s 帶 feature %s，但 dispatch.json 沒有 session 條目 %s" % (e["OPSX_KEY"], me["feature"], session_key))
    slug, branch, kind, model = e["OPSX_PLAN"].split("\t")
    d["%s/%s" % (repo, slug)] = session_member(d[session_key], me["feature"], slug, branch, kind, model, me.get("mode"), e["OPSX_AT"])


def session_member(session: dict, feature: str, slug: str, branch: str, kind: str, model: str, mode: str, at: str) -> dict:
    """feature session 的成員條目：pane 層的欄位取自 session 條目，herdr 名與 feature 是 feature 名，via 指向 @<feature>。
    chain 接下一個主 change 與 coordinate 代為收尾後叫醒下一個共用。"""
    entry = _child_entry(session, slug, branch, kind, model, mode, session.get("worktree"), at)
    entry["herdr_name"] = entry["feature"] = feature
    entry["via"] = "@" + feature
    return entry


def register_fan_out(d: dict) -> None:
    """jsonfile.update 的 mutate：替每張子卡寫代管條目，父卡記交接。參數走環境變數（OPSX_KEY、OPSX_PARENT、OPSX_PLAN、OPSX_AT）。"""
    e = os.environ
    me = d[e["OPSX_KEY"]]
    repo = e["OPSX_KEY"].split("/", 1)[0]
    mode = "autopilot" if me.get("mode") == "drive" else me.get("mode")
    kids = []
    for line in e["OPSX_PLAN"].splitlines():
        slug, branch, kind, model = line.split("\t")
        kids.append(slug)
        entry = _child_entry(me, slug, branch, kind, model, mode, None, e["OPSX_AT"])
        entry["via"] = e["OPSX_PARENT"]
        entry["herdr_name"] = me.get("herdr_name") or e["OPSX_PARENT"]
        d["%s/%s" % (repo, slug)] = entry
    me["handed_to"] = kids
    me["handed_at"] = e["OPSX_AT"]


if __name__ == "__main__":
    if len(sys.argv) == 6 and sys.argv[1] == "children":
        for row in children(*sys.argv[2:]):
            print("\t".join(row))
    elif len(sys.argv) == 3 and sys.argv[1] == "continue":
        me = jsonfile.load(sys.argv[2])[os.environ["OPSX_KEY"]]
        old_name, mode = me.get("herdr_name") or os.environ["OPSX_PARENT"], me.get("mode")
        jsonfile.update(sys.argv[2], register_continue)
        print(old_name, mode)   # 寫成功才印：chain.sh 靠退出碼判斷寫入成敗
    elif len(sys.argv) == 6 and sys.argv[1] == "siblings":
        top, repo, wt, d = sys.argv[2], sys.argv[3], os.path.realpath(sys.argv[4]), jsonfile.load(sys.argv[5])
        # 單卡與 session 的 worktree 都在 .claude/worktrees/<名>，名字會撞：認 session 條目記下的 worktree，不認目錄名
        hit = [k.split("/@", 1)[1] for k, v in d.items()
               if k.startswith(repo + "/@") and v.get("worktree") and os.path.realpath(v["worktree"]) == wt]
        if hit:
            print("\n".join(session_members(top, repo, hit[0], d)))
    elif len(sys.argv) == 6 and sys.argv[1] == "unclaimed":
        for row in unclaimed(*sys.argv[2:]):
            print("\t".join(row))
    elif len(sys.argv) == 5 and sys.argv[1] == "deps":
        print("\n".join(sub_deps(*sys.argv[2:])))
    elif len(sys.argv) == 4 and sys.argv[1] == "card-deps":
        wp_path = os.path.join(sys.argv[2], "openspec", "workplan.yaml")
        # 沒有 workplan 就沒有依賴
        features = (load_workplan(wp_path).get("features") or []) if os.path.exists(wp_path) else []
        prs = [pr for f in features for pr in f.get("prs") or []]
        cycle = dep_cycle(sys.argv[2], prs, features, sys.argv[3])
        if cycle:
            sys.exit("deps: 依賴成環：" + " → ".join(cycle))
        for d in card_deps(prs, features, sys.argv[3]):
            print("%s\t%s" % (d, dep_status(sys.argv[2], prs, d)))
    elif len(sys.argv) in (4, 5) and sys.argv[1] == "open-dep-branches":
        # 第 4 個參數是錯誤訊息的指令名：map-range 與 opsx deps --branches 共用這份清單
        who = sys.argv[4] if len(sys.argv) == 5 else "map-range"
        wp_path = os.path.join(sys.argv[2], "openspec", "workplan.yaml")
        features = (load_workplan(wp_path).get("features") or []) if os.path.exists(wp_path) else []
        prs = [pr for f in features for pr in f.get("prs") or []]
        cycle = dep_cycle(sys.argv[2], prs, features, sys.argv[3])
        if cycle:
            sys.exit("%s: 依賴成環：%s" % (who, " → ".join(cycle)))
        try:
            print("\n".join(open_dep_branches(sys.argv[2], prs, features, sys.argv[3])))
        except ValueError as e:
            sys.exit("%s: %s" % (who, e))
    elif len(sys.argv) == 4 and sys.argv[1] == "feature":
        for row in feature_plan(sys.argv[2], sys.argv[3]):
            print("\t".join(row))
    elif len(sys.argv) == 3 and sys.argv[1] == "session":
        jsonfile.update(sys.argv[2], register_session)
        print(jsonfile.load(sys.argv[2])[os.environ["OPSX_KEY"]]["feature"])
    elif len(sys.argv) == 3 and sys.argv[1] == "fan-out":
        print(jsonfile.load(sys.argv[2])[os.environ["OPSX_KEY"]].get("mode"))
        jsonfile.update(sys.argv[2], register_fan_out)
    else:
        sys.exit("用法：chain.py children|unclaimed <top> <repo> <父卡 slug> <dispatch.json> | chain.py feature <top> <feature> | chain.py deps <top> <主> <子> | chain.py card-deps <top> <卡> | chain.py open-dep-branches <top> <卡> | chain.py siblings <top> <repo> <worktree> <dispatch.json> | chain.py continue|session|fan-out <dispatch.json>")
