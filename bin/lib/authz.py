"""授權閘門信任的授權資料的唯一讀寫口。

存在 <OPSX_STATE_DIR>-protected/，不在任何 session 的 additionalDirectories 內，沙盒內寫不進去。
寫入只准從沙盒外來：opsx merge、opsx answer、opsx init、授權閘門 hook。
- authz.json：合併核准、這張卡的 grants、這次的 once、閘門記下的卡模式，
  格式 {"<repo>/<slug>": {"merge_approved", "merge_approved_at", "grants": [], "once": [], "mode"}}。
  dispatch.json 裡的同名欄位閘門一律不看。
- grants.toml：「這個 repo 永遠」的授權，[repos."<repo>"] <action> = true。state 目錄裡的同名檔不給任何授權。
"""
from __future__ import annotations

import os
import sys
import tomllib

# opsx init 以 python -I 直接跑這支（-I 不把腳本目錄放進 sys.path）
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jsonfile  # noqa: E402
import safefile  # noqa: E402

GRANTS_HEADER = (
    "# 「這個 repo 永遠」那級的授權，由 opsx answer --grant repo 寫入；不要手改，也不要放回 state 目錄（那裡的不算數）。\n"
    "# 每 repo 一個表：push、mr、migrate 等動作的布林，MCP 工具每支一個完整工具名的鍵。merge 永遠不可寫。\n"
)


def protected_dir(state_dir: str) -> str:
    return os.path.normpath(state_dir) + "-protected"


def path(state_dir: str) -> str:
    return os.path.join(protected_dir(state_dir), "authz.json")


def load(state_dir: str) -> dict:
    """缺檔、壞檔都回 {}：沒有授權。"""
    return jsonfile.load(path(state_dir))


def _denied(d: str, e: OSError) -> SystemExit:
    return SystemExit("opsx: 受保護位置 %s 寫不進去（%s）；這個動作要在沙盒外跑（終端機或看板），不能在 agent 的沙盒裡跑" % (d, e))


def update(state_dir: str, mutate) -> dict:
    d = protected_dir(state_dir)
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        return jsonfile.update(path(state_dir), mutate)
    except PermissionError as e:
        raise _denied(d, e)


def stop_mode(state_dir: str, key: str) -> None:
    """停卡時把受保護位置的卡模式也改成 stopped。在沙盒裡跑寫不進就略過：看板的 collect 會在 pane 不在後補（design D14）。"""
    try:
        update(state_dir, lambda d: d.setdefault(key, {}).update(mode="stopped"))
    except SystemExit:
        pass


def grants_path(state_dir: str) -> str:
    return os.path.join(protected_dir(state_dir), "grants.toml")


def write_grants(state_dir: str, text: str) -> None:
    d = protected_dir(state_dir)
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        safefile.write_atomic(grants_path(state_dir), text)
        # 受保護的 grants.toml 寫過一次（搬遷或 opsx answer --grant repo）之後，舊檔再也不匯入：
        # 使用者收回到只剩檔頭時，留在 state 目錄沒改到名的舊檔不能把授權搬回來
        open(imported_mark(state_dir), "a").close()
    except PermissionError as e:
        raise _denied(d, e)


def imported_mark(state_dir: str) -> str:
    return os.path.join(protected_dir(state_dir), "grants.imported")


def migrate_grants(state_dir: str) -> str:
    """把 state 目錄的舊 grants.toml 搬進受保護位置，回給使用者看的一行；沒有舊檔回空字串。

    受保護位置已經有 grants.toml 時不覆蓋。不論搬不搬，舊檔都改名成 grants.toml.migrated，之後誰都不讀它。
    搬之前 worker 可能已改過舊檔，所以把搬了哪些授權逐一印出來。
    """
    old = os.path.join(state_dir, "grants.toml")
    if not os.path.lexists(old):
        return ""
    gone = old + ".migrated"
    if os.path.exists(imported_mark(state_dir)) or _has_repo_grants(grants_path(state_dir)):
        return "opsx: 受保護位置已有 grants.toml，舊的 %s 沒有搬，%s" % (old, _retire(old, gone))
    try:
        text = open(old, encoding="utf-8").read()
        repos = tomllib.loads(text).get("repos", {})
    except (OSError, UnicodeDecodeError, tomllib.TOMLDecodeError) as e:
        return "opsx: 舊的 %s 讀不了（%s），沒有搬；修好再跑一次 opsx init" % (old, e)
    try:
        write_grants(state_dir, text)
    except SystemExit as e:
        # 在沙盒裡跑的 opsx answer（協調者）寫不進受保護位置：舊檔留著，等沙盒外那次再搬，作答照常
        return "%s；舊的 %s 沒有搬" % (e, old)
    given = ["%s：%s" % (r, "、".join(a for a, v in t.items() if v is True) or "無")
             for r, t in repos.items() if isinstance(t, dict)]
    return "opsx: 已把 %s 搬進 %s（%s），%s" % (old, grants_path(state_dir), "；".join(given) or "沒有授權", _retire(old, gone))


def _has_repo_grants(p: str) -> bool:
    """受保護位置的 grants.toml 有任何 [repos.*] 表。init 建的只有檔頭的檔不算，舊檔壞掉、修好重跑時才搬得進去。
    讀不了的檔當成有，不拿舊檔蓋掉它。"""
    if not os.path.exists(p):
        return False
    try:
        return bool(tomllib.loads(open(p, encoding="utf-8").read()).get("repos"))
    except (OSError, UnicodeDecodeError, tomllib.TOMLDecodeError):
        return True


def _retire(old: str, gone: str) -> str:
    """舊檔改名成 .migrated；沙盒裡（templates/settings.opsx.json 不准寫 state 目錄的 grants.toml）改不了名就留著，不擋作答。"""
    try:
        os.replace(old, gone)
    except OSError as e:
        return "舊檔沒改名（%s），下次在沙盒外跑 opsx init 會改名" % e
    return "舊檔改名成 %s" % gone


if __name__ == "__main__":
    # opsx init --global：authz.py migrate <state 目錄> 印搬遷結果；authz.py header 印受保護位置 grants.toml 的檔頭
    if sys.argv[1:2] == ["migrate"]:
        print(migrate_grants(sys.argv[2]))
    elif sys.argv[1:2] == ["header"]:
        print(GRANTS_HEADER, end="")
    else:
        raise SystemExit("用法：authz.py migrate <state 目錄> | authz.py header")
