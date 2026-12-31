#!/usr/bin/env bash
# 用法: gate-check.sh --mode pr|add-module|check-reverse-deps|full-verify [--branch B] [--scope "glob,glob"] [--module M]
# 結束碼: 0 通過  1 退件  2 需升級審查  3 用法或環境錯誤
# 一律從受保護分支取出本腳本再執行；不執行待審分支的任何程式。
exec python3 -I - "$@" <<'PY'
import argparse, fnmatch, json, subprocess, sys
import yaml
def die(code, msg, files=()):
    print(json.dumps({"exit": code, "reason": msg, "files": list(files)}, ensure_ascii=False)); sys.exit(code)
def git(*a):
    r = subprocess.run(["git", *a], capture_output=True, text=True)
    if r.returncode: die(3, "git " + " ".join(a) + ": " + r.stderr.strip())
    return r.stdout
p = argparse.ArgumentParser()
p.add_argument("--mode", required=True, choices=["pr", "add-module", "check-reverse-deps", "full-verify"])
p.add_argument("--branch", default="HEAD"); p.add_argument("--base", default="origin/master")
p.add_argument("--scope", default=""); p.add_argument("--module")
a = p.parse_args()
def show(ref, path): return git("show", f"{ref}:{path}")
# pr 模式的規則取自受保護分支；模組增刪則檢查分支上的新清冊
ref = a.base if a.mode == "pr" else a.branch
cfg = yaml.safe_load(show(ref, "modules.yaml"))
mods = {m["name"]: m for m in cfg["modules"]}
tree = git("ls-tree", "-r", "--name-only", a.branch).splitlines()
def verify():
    for n, m in mods.items():
        if not any(f.startswith(m["path"] + "/") for f in tree): die(1, f"模組 {n} 路徑不存在", [m["path"]])
        bad = [d for d in m.get("depends_on", []) if d not in mods]
        if bad: die(1, f"模組 {n} 依賴不存在的模組", bad)
    def walk(n, seen):
        if n in seen: die(1, "循環相依", [*seen, n])
        for d in mods[n].get("depends_on", []): walk(d, [*seen, n])
    for n in mods: walk(n, [])
    if len(show(a.branch, "AGENTS.md").splitlines()) > 30: die(1, "AGENTS.md 超過 30 行", ["AGENTS.md"])
    try: json.loads(show(a.branch, ".gate/status.json"))
    except ValueError: die(1, "status.json 不是合法 JSON", [".gate/status.json"])
if a.mode in ("add-module", "check-reverse-deps") and not a.module: die(3, "需要 --module")
if a.mode == "check-reverse-deps":
    users = [n for n, m in mods.items() if a.module in m.get("depends_on", [])]
    if users: die(1, "仍有模組依賴它", users)
    die(0, "清冊內無反向相依（未掃 import）")
verify()
if a.mode == "add-module":
    if a.module not in mods: die(1, "modules.yaml 未登記該模組", [a.module])
    if f'{mods[a.module]["path"]}/AGENTS.md' not in tree: die(1, "模組缺 AGENTS.md", [a.module])
if a.mode != "pr": die(0, "結構檢查通過；測試未執行")
changed = git("diff", "--name-only", "--no-renames", f"{a.base}...{a.branch}").splitlines()
scope = [s for s in a.scope.replace(",", " ").split() if s]
if not scope: die(3, "pr 模式需要 --scope")
hit = lambda f, pats: any(fnmatch.fnmatchcase(f, x) for x in pats)
out = [f for f in changed if f != ".gate/status.json" and not hit(f, scope)]
if out: die(1, "超出 WRITE_SCOPE", out)
for who, pats in cfg.get("escalate", {}).items():
    f = [x for x in changed if hit(x, pats)]
    if f: die(2, f"需 {who} 審查", f)
die(0, "通過；測試未執行")
PY
