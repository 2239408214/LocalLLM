#!/usr/bin/env python3
"""通过 GitHub REST API 创建仓库、上传本目录全部文件、触发 Actions。
只需 api.github.com 可达，不需要 git / github.com 连通。
用法：
  GH_TOKEN=ghp_xxx python3 push_to_github.py --repo OWNER/REPO [--private]
Token 权限：fine-grained token 需 Contents: read+write、Actions: read+write；
classic token 需 repo scope。
"""
import argparse, os, sys, base64, urllib.request, urllib.error, json, time

API = "https://api.github.com"

def req(method, path, token, data=None):
    r = urllib.request.Request(API + path, method=method)
    r.add_header("Authorization", f"Bearer {token}")
    r.add_header("Accept", "application/vnd.github+json")
    r.add_header("X-GitHub-Api-Version", "2022-11-28")
    body = None
    if data is not None:
        body = json.dumps(data).encode()
        r.add_header("Content-Type", "application/json")
    r.data = body
    try:
        with urllib.request.urlopen(r, timeout=90) as resp:
            raw = resp.read()
            return resp.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {"raw": raw[:200].decode(errors="replace")}

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True, help="OWNER/REPO，例如 YG/LocalLLM")
    ap.add_argument("--private", action="store_true", help="创建私有仓库")
    ap.add_argument("--branch", default="main")
    ap.add_argument("--skip-create", action="store_true", help="仓库已存在时跳过创建")
    args = ap.parse_args()
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not token:
        sys.exit("请设置 GH_TOKEN 环境变量")
    if "/" not in args.repo:
        sys.exit("--repo 格式应为 OWNER/REPO")
    owner, repo = args.repo.split("/", 1)

    if not args.skip_create:
        st, d = req("POST", "/user/repos", token,
                    {"name": repo, "private": args.private, "auto_init": False})
        if st == 201:
            print("仓库已创建:", d.get("html_url"))
        elif st == 422 and "already exists" in json.dumps(d).lower():
            print("仓库已存在，继续上传")
        else:
            sys.exit(f"创建仓库失败 HTTP {st}: {d}")

    root = os.path.dirname(os.path.abspath(__file__))
    files = []
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in (".git", "build", "DerivedData", "__pycache__")]
        for fn in fns:
            files.append(os.path.relpath(os.path.join(dp, fn), root))
    # workflow 最后上传，避免前面 commit 触发到不完整的 workflow
    files.sort(key=lambda p: (".github/workflows" in p, p))
    print(f"共 {len(files)} 个文件待上传")
    for rel in files:
        with open(os.path.join(root, rel), "rb") as f:
            content = base64.b64encode(f.read()).decode()
        path = "contents/" + rel.replace(os.sep, "/")
        st, d = req("PUT", f"/repos/{owner}/{repo}/{path}", token,
                    {"message": f"add {rel}", "content": content, "branch": args.branch})
        if st in (200, 201):
            print("  上传 OK:", rel)
        else:
            print("  上传失败:", rel, st, d.get("message", ""))

    time.sleep(2)
    st, d = req("POST",
                f"/repos/{owner}/{repo}/actions/workflows/build_ipa.yml/dispatches",
                token, {"ref": args.branch})
    if st in (200, 201, 204):
        print("已触发 Actions。查看:", f"https://github.com/{owner}/{repo}/actions")
    else:
        print("触发 Actions 失败 HTTP", st, d)

if __name__ == "__main__":
    main()
