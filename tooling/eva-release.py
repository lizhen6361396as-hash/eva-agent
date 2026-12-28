#!/usr/bin/env python3
"""EVA Agent 一键更新流程（在手机上运行）：

    git 工作区干净并已提交 → 同步公开源码并推送 → 云端编译并创建 Release
    → 等待完成 → 下载 artifact 校验 SHA-256 / 包名 / 签名 → 复制 APK 到下载目录

用法（在源码仓库里）：
    python3 tooling/eva-release.py

可选：
    --run-id ID     不触发新构建，直接下载/校验已有 Run
    --skip-push     不同步、不推送公开源码，只触发云端编译与发布
    --no-copy       不把 APK 复制到 /sdcard/Download
    --timeout SEC   等待构建的最长秒数（默认 2700）

凭据：环境变量 EVA_GH_TOKEN / GITHUB_TOKEN，或默认读取 ~/.gh-device-token。
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

PUBLIC_REPO = "lizhen6361396as-hash/eva-agent"
WORKFLOW = "eva-agent-apk.yml"
PUBLIC_BRANCH = "main"
PUBLIC_REMOTE = "public"

SOURCE_REPO = Path(__file__).resolve().parent.parent
OPENSOURCE_DIR = Path(os.environ.get("EVA_OPENSOURCE_DIR", "/root/workspace/eva-agent-opensource"))
SYNC_SCRIPT = Path(os.environ.get("EVA_SYNC_SCRIPT", "/root/.dsh/skills/eva-agent-opensource/scripts/sync.py"))
TOKEN_FILE = Path(os.environ.get("EVA_GH_TOKEN_FILE", "/root/.gh-device-token"))
APK_DIR = Path(os.environ.get("EVA_APK_DIR", "/sdcard/Download"))

EXPECTED_PACKAGE = "io.github.ccch1mneyyy.dsh_app.eva"
EXPECTED_LABEL = "EVA Agent"
EXPECTED_CERT = "2c6ba1dc7d2aaeeb8873584aa3e2646372910ad052e72940508b20e9cbcabe5c"
EXPECTED_SIGNING = "repo-release"

API = "https://api.github.com"


def log(message: str) -> None:
    print(message, flush=True)


def fail(message: str):
    raise SystemExit(f"[eva-release] 失败：{message}")


def token() -> str:
    for name in ("EVA_GH_TOKEN", "GITHUB_TOKEN"):
        value = os.environ.get(name, "").strip()
        if value:
            return value
    if TOKEN_FILE.is_file():
        value = TOKEN_FILE.read_text(encoding="utf-8").strip()
        if value:
            return value
    fail("缺少 GitHub token（EVA_GH_TOKEN / GITHUB_TOKEN / ~/.gh-device-token）")


def run(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(cmd, cwd=str(cwd) if cwd else None, env=env, text=True, capture_output=True)
    if check and result.returncode != 0:
        fail(f"命令失败：{' '.join(cmd)}\n{result.stdout}\n{result.stderr}")
    return result


def git(*args: str, cwd: Path | None = None, env: dict[str, str] | None = None, check: bool = True) -> subprocess.CompletedProcess:
    return run(["git", *args], cwd=cwd, env=env, check=check)


def api(path: str, method: str = "GET", data: object | None = None) -> object:
    headers = {
        "Authorization": "Bearer " + token(),
        "User-Agent": "eva-agent-release",
        "Accept": "application/vnd.github+json",
    }
    body = None
    if data is not None:
        body = json.dumps(data).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(API + path, method=method, data=body, headers=headers)
    last = ""
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request, timeout=40) as response:
                raw = response.read()
            return json.loads(raw) if raw else None
        except urllib.error.HTTPError as error:
            detail = error.read().decode("utf-8", "replace")[:600]
            if error.code >= 500 and attempt < 3:
                last = f"HTTP {error.code}\n{detail}"
                time.sleep(4 * (attempt + 1))
                continue
            fail(f"GitHub API {method} {path} → HTTP {error.code}\n{detail}")
        except (urllib.error.URLError, OSError) as error:
            if attempt < 3:
                last = str(error)
                time.sleep(4 * (attempt + 1))
                continue
            fail(f"GitHub API {method} {path} 网络错误：{error}")
    fail(f"GitHub API {method} {path} 重试失败：{last}")


def parse_time(value: str) -> float:
    return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()


def askpass_file(workdir: Path) -> Path:
    """GIT_ASKPASS that answers with the token; kept only for the duration of the push."""
    secret = workdir / "askpass-token"
    secret.write_text(token(), encoding="utf-8")
    os.chmod(secret, 0o600)
    script = workdir / "askpass.sh"
    script.write_text(f"#!/bin/sh\ncat '{secret}'\n", encoding="utf-8")
    os.chmod(script, 0o700)
    return script


def sync_and_push_source() -> str:
    """Copy tracked source into the public copy, commit and push it to main."""
    source_sha = git("rev-parse", "--short=12", "HEAD", cwd=SOURCE_REPO).stdout.strip()
    if SYNC_SCRIPT.is_file():
        log(f"[1/6] 同步公开源码副本（{source_sha}）…")
        result = run([sys.executable, str(SYNC_SCRIPT)], env={**os.environ, "EVA_SRC": str(SOURCE_REPO), "EVA_DST": str(OPENSOURCE_DIR)})
        if result.stdout.strip():
            log(result.stdout.strip())
    else:
        log(f"[1/6] 跳过同步（未找到 {SYNC_SCRIPT}）")
    raw = git("status", "--porcelain=v1", "-z", cwd=OPENSOURCE_DIR).stdout
    entries = raw.split("\0")
    paths: list[str] = []
    index = 0
    while index < len(entries):
        entry = entries[index]
        index += 1
        if len(entry) < 4:
            continue
        code, path = entry[:2], entry[3:]
        paths.append(path)
        if code[0] in "RC" and index < len(entries):
            paths.append(entries[index])
            index += 1
    if paths:
        git("add", "-A", "--", *paths, cwd=OPENSOURCE_DIR)
        git(
            "-c", "user.name=EVA Agent Contributors",
            "-c", "user.email=eva-agent@users.noreply.github.com",
            "commit", "-q", "-m", f"chore: sync EVA Agent source {source_sha}",
            cwd=OPENSOURCE_DIR,
        )
        log(f"      已提交 {len(paths)} 个文件改动")
    else:
        log("      公开副本无变化")
    with tempfile.TemporaryDirectory(prefix="eva-push-") as tmp:
        askpass = askpass_file(Path(tmp))
        env = {
            **os.environ,
            "GIT_ASKPASS": str(askpass),
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_AUTHOR_NAME": "EVA Agent Contributors",
            "GIT_AUTHOR_EMAIL": "eva-agent@users.noreply.github.com",
            "GIT_COMMITTER_NAME": "EVA Agent Contributors",
            "GIT_COMMITTER_EMAIL": "eva-agent@users.noreply.github.com",
        }
        pushed = None
        for attempt in range(4):
            pushed = git("-c", "credential.helper=", "push", PUBLIC_REMOTE, f"{PUBLIC_BRANCH}:{PUBLIC_BRANCH}", cwd=OPENSOURCE_DIR, env=env, check=False)
            if pushed.returncode == 0:
                break
            time.sleep(4 * (attempt + 1))
        if pushed.returncode != 0:
            fail(f"推送公开仓库失败：{pushed.stderr.strip()[-400:]}")
        local = git("rev-parse", "HEAD", cwd=OPENSOURCE_DIR).stdout.strip()
        deadline = time.time() + 60
        remote = ""
        while time.time() < deadline:
            remote = (api(f"/repos/{PUBLIC_REPO}/branches/{PUBLIC_BRANCH}").get("commit") or {}).get("sha", "")
            if remote == local:
                break
            time.sleep(3)
        if local != remote:
            fail(f"公开仓库 main 与本地不一致：{local} != {remote}")
        log(f"      已推送 {PUBLIC_REPO}@{PUBLIC_BRANCH} → {local[:12]}")
    return source_sha


def dispatch_release() -> int:
    log(f"[2/6] 触发 {PUBLIC_REPO} 的 {WORKFLOW}（publish=true）…")
    started = time.time() - 20
    api(f"/repos/{PUBLIC_REPO}/actions/workflows/{WORKFLOW}/dispatches", "POST", {"ref": PUBLIC_BRANCH, "inputs": {"publish": "true"}})
    deadline = time.time() + 120
    while time.time() < deadline:
        runs = api(f"/repos/{PUBLIC_REPO}/actions/workflows/{WORKFLOW}/runs?branch={PUBLIC_BRANCH}&event=workflow_dispatch&per_page=10")
        for row in runs.get("workflow_runs", []):
            if parse_time(row["created_at"]) >= started:
                log(f"      Run #{row['id']}  {row['html_url']}")
                return int(row["id"])
        time.sleep(4)
    fail("两分钟内没有等到新触发的 Run；请检查 GitHub Actions 是否正常。")


def wait_run(run_id: int, timeout: int) -> dict:
    log(f"[3/6] 等待 Run #{run_id} 完成…")
    deadline = time.time() + timeout
    last = ""
    while time.time() < deadline:
        row = api(f"/repos/{PUBLIC_REPO}/actions/runs/{run_id}")
        status = f"{row.get('status')} / {row.get('conclusion') or '-'}"
        if status != last:
            log(f"      {time.strftime('%H:%M:%S')} {status}")
            last = status
        if row.get("status") == "completed":
            if row.get("conclusion") != "success":
                fail(f"云端构建未成功（{row.get('conclusion')}）：{row.get('html_url')}")
            return row
        time.sleep(15)
    fail(f"等待构建超时（{timeout}s）：https://github.com/{PUBLIC_REPO}/actions/runs/{run_id}")


def download_artifact(run_id: int, workdir: Path) -> Path:
    artifacts = api(f"/repos/{PUBLIC_REPO}/actions/runs/{run_id}/artifacts").get("artifacts", [])
    match = next((item for item in artifacts if item["name"] == "eva-agent-apk"), None)
    if not match:
        fail(f"Run #{run_id} 没有 eva-agent-apk artifact")
    if match.get("expired"):
        fail("artifact 已过期，请用 --run-id 之外的方式重新触发构建")
    log(f"[4/6] 下载 artifact（{match['size_in_bytes'] / 1e6:.1f} MB）…")
    # GitHub answers with a short-lived blob URL; Authorization must NOT follow it.
    request = urllib.request.Request(
        match["archive_download_url"],
        headers={"Authorization": "Bearer " + token(), "User-Agent": "eva-agent-release"},
    )
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    direct = urllib.request.build_opener(NoRedirect)
    location = ""
    try:
        with direct.open(request, timeout=60) as response:
            location = response.headers.get("Location", "")
    except urllib.error.HTTPError as error:
        location = error.headers.get("Location", "")
    if not location:
        fail("无法取得 artifact 下载地址")
    archive = workdir / "artifact.zip"
    with urllib.request.urlopen(urllib.request.Request(location, headers={"User-Agent": "eva-agent-release"}), timeout=300) as response, archive.open("wb") as sink:
        shutil.copyfileobj(response, sink, length=1 << 20)
    with zipfile.ZipFile(archive) as bundle:
        bundle.extractall(workdir)
    return workdir


def verify(workdir: Path) -> tuple[str, str, str]:
    log("[5/6] 校验 APK …")
    sums = workdir / "SHA256SUMS"
    verify_txt = workdir / "VERIFY.txt"
    if not sums.is_file() or not verify_txt.is_file():
        fail("artifact 里缺少 SHA256SUMS 或 VERIFY.txt")
    expected_hash = None
    apk_name = None
    for line in sums.read_text(encoding="utf-8").splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].endswith(".apk"):
            expected_hash, apk_name = parts[0].lower(), parts[1]
            break
    apk = workdir / (apk_name or "")
    if not apk.is_file():
        fail("artifact 里没有声明的 APK 文件")
    digest = hashlib.sha256(apk.read_bytes()).hexdigest()
    if digest != expected_hash:
        fail(f"APK SHA-256 不一致：{digest} != {expected_hash}")
    fields = {}
    for line in verify_txt.read_text(encoding="utf-8").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            fields[key.strip()] = value.strip()
    checks = {
        "package": EXPECTED_PACKAGE,
        "label": EXPECTED_LABEL,
        "signing": EXPECTED_SIGNING,
        "cert_sha256": EXPECTED_CERT,
    }
    for key, want in checks.items():
        if fields.get(key) != want:
            fail(f"VERIFY.txt 的 {key} 不符：{fields.get(key)!r}，期望 {want!r}")
    version_name = fields.get("versionName") or "?"
    version_code = fields.get("versionCode") or "?"
    log(f"      {apk_name} · {version_name}（{version_code}）· {EXPECTED_SIGNING} · {digest[:16]}…")
    return apk_name, version_name, version_code


def check_release(version_name: str, version_code: str, apk_name: str) -> str:
    tag = f"eva-{version_name}-{version_code}"
    deadline = time.time() + 90
    while time.time() < deadline:
        try:
            release = api(f"/repos/{PUBLIC_REPO}/releases/tags/{tag}")
        except SystemExit:
            time.sleep(5)
            continue
        names = {asset["name"] for asset in release.get("assets", [])}
        needed = {apk_name, "SHA256SUMS", "VERIFY.txt"}
        if needed <= names:
            log(f"[6/6] Release {tag} 已发布：{release['html_url']}")
            return release["html_url"]
        time.sleep(5)
    fail(f"Release {tag} 没找到（或资产不全）")


def main() -> None:
    parser = argparse.ArgumentParser(description="EVA Agent 一键更新流程")
    parser.add_argument("--run-id", type=int, default=0, help="跳过编译，直接处理已有 Run")
    parser.add_argument("--skip-push", action="store_true", help="不同步/不推送公开源码")
    parser.add_argument("--no-copy", action="store_true", help="不复制 APK 到手机下载目录")
    parser.add_argument("--timeout", type=int, default=2700, help="等待构建的最长秒数")
    args = parser.parse_args()

    token()
    if not args.run_id:
        status = git("status", "--porcelain", cwd=SOURCE_REPO).stdout.strip()
        if status:
            fail("源码仓库工作区不干净，请先提交改动。\n" + status[:800])
        if args.skip_push:
            log("[1/6] 跳过公开源码同步与推送")
            source_sha = git("rev-parse", "--short=12", "HEAD", cwd=SOURCE_REPO).stdout.strip()
        else:
            source_sha = sync_and_push_source()
        run_id = dispatch_release()
    else:
        run_id = args.run_id
        log(f"使用已有 Run #{run_id}")
        source_sha = "?"

    wait_run(run_id, args.timeout)
    with tempfile.TemporaryDirectory(prefix="eva-release-") as tmp:
        workdir = download_artifact(run_id, Path(tmp))
        apk_name, version_name, version_code = verify(workdir)
        release_url = check_release(version_name, version_code, apk_name)
        log("")
        log(f"完成：source {source_sha} · run {run_id} · tag eva-{version_name}-{version_code}")
        log(f"Release：{release_url}")
        if not args.no_copy:
            apk = workdir / apk_name
            if APK_DIR.is_dir():
                dest = APK_DIR / f"EVA-Agent-2K-FINAL-arm64-{run_id}.apk"
                shutil.copyfile(apk, dest)
                log(f"APK：{dest}")
            else:
                log(f"未找到下载目录 {APK_DIR}，APK 未复制")


if __name__ == "__main__":
    main()
