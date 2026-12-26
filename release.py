import datetime
import os
import re
import subprocess
import sys
from pathlib import Path
import requests

ROOT = Path(__file__).resolve().parent
ENV_FILE = ROOT / ".release.env"
PUBSPEC_FILE = ROOT / "pubspec.yaml"
CONSTANTS_FILE = ROOT / "lib" / "core" / "constants.dart"
APK_PATH = ROOT / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
CHANGELOG_ANCHOR = "// [AUTO_CHANGELOG_ANCHOR]"


def load_env() -> dict:
    if not ENV_FILE.exists():
        sys.exit("❌ 未找到 .release.env 配置文件，请先创建并填写 Token。")
    env = {}
    for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        env[k.strip()] = v.strip().strip('"').strip("'")
    return env


def run_cmd(cmd: list[str]):
    print(f"\n▶ 执行: {' '.join(cmd)}")
    subprocess.run(cmd, cwd=ROOT, check=True, shell=(os.name == "nt"))


def raise_with_detail(resp: requests.Response):
    if not resp.ok:
        print(f"❌ 接口返回异常 ({resp.status_code}): {resp.text}")
        resp.raise_for_status()


def get_current_version() -> tuple[str, int]:
    pub_text = PUBSPEC_FILE.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([^\s#]+)", pub_text, flags=re.MULTILINE)
    if not m:
        sys.exit("❌ 无法从 pubspec.yaml 读取 version")
    full = m.group(1).strip()
    if "+" in full:
        base, build_str = full.split("+", 1)
        try:
            return base.strip(), int(build_str.strip())
        except ValueError:
            return base.strip(), 0
    return full, 0


def build_next_version(raw_ver: str, cur_base: str, next_build: int) -> str:
    clean = raw_ver.strip().lstrip("vV")
    if not clean:
        return f"{cur_base}+{next_build}"
    if "+" in clean:
        return clean
    return f"{clean}+{next_build}"


def _escape_dart_str(text: str) -> str:
    return (
        text.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("$", "\\$")
        .replace("\r\n", "\n")
        .replace("\n", "\\n")
    )


def sync_version_and_changelog(new_version: str, notes: str) -> str:
    pub_text = PUBSPEC_FILE.read_text(encoding="utf-8")
    pub_text = re.sub(
        r"^version:\s*.*$",
        f"version: {new_version}",
        pub_text,
        count=1,
        flags=re.MULTILINE,
    )
    PUBSPEC_FILE.write_text(pub_text, encoding="utf-8")

    display_ver = new_version.split("+")[0]
    today_str = datetime.date.today().isoformat()

    if CONSTANTS_FILE.exists():
        const_text = CONSTANTS_FILE.read_text(encoding="utf-8")
        const_text = re.sub(
            r'static const String appVersion\s*=\s*"[^"]*";',
            f'static const String appVersion = "{display_ver}";',
            const_text,
        )

        if CHANGELOG_ANCHOR in const_text:
            const_text = re.sub(
                rf'\s*\{{\s*"version":\s*"{re.escape(display_ver)}",.*?\}},',
                "",
                const_text,
                flags=re.DOTALL,
            )
            escaped_notes = _escape_dart_str(notes)
            new_entry = (
                f"{CHANGELOG_ANCHOR}\n"
                f"    {{\n"
                f'      "version": "{display_ver}",\n'
                f'      "date": "{today_str}",\n'
                f'      "notes": "{escaped_notes}",\n'
                f"    }},"
            )
            const_text = const_text.replace(CHANGELOG_ANCHOR, new_entry, 1)

        CONSTANTS_FILE.write_text(const_text, encoding="utf-8")

    print(f"✅ 已同步版本号与更新记录: {new_version} (界面显示: v{display_ver})")
    return new_version


def build_apk(env: dict):
    cmd = ["flutter", "build", "apk", "--release"]
    if env.get("SUPABASE_URL"):
        cmd.append(f"--dart-define=SUPABASE_URL={env['SUPABASE_URL']}")
    if env.get("SUPABASE_ANON_KEY"):
        cmd.append(f"--dart-define=SUPABASE_ANON_KEY={env['SUPABASE_ANON_KEY']}")
    run_cmd(cmd)
    if not APK_PATH.exists():
        sys.exit(f"❌ 打包完成但未找到安装包: {APK_PATH}")


def push_git(tag: str):
    remotes = subprocess.check_output(
        ["git", "remote"], cwd=ROOT, text=True
    ).splitlines()
    status = subprocess.check_output(
        ["git", "status", "--porcelain"], cwd=ROOT, text=True
    ).strip()
    if status:
        run_cmd(["git", "add", "."])
        run_cmd(["git", "commit", "-m", f"chore(release): {tag}"])
    for remote in remotes:
        # 推送前先检查是否落后于远端，避免 non-fast-forward 中断后续双平台 Release 上传
        subprocess.run(
            ["git", "fetch", remote, "main"],
            cwd=ROOT,
            check=False,
        )
        behind = subprocess.check_output(
            ["git", "rev-list", "--count", f"main..{remote}/main"],
            cwd=ROOT,
            text=True,
        ).strip()
        if behind.isdigit() and int(behind) > 0:
            raise RuntimeError(
                f"本地 main 落后 {remote}/main 共 {behind} 个提交，"
                f"请先执行 `git pull --rebase {remote} main` 处理后再发布。"
            )
        run_cmd(["git", "push", remote, "main"])


def publish_github(env: dict, tag: str, notes: str, is_prerelease: bool, apk_name: str):
    owner = env["GITHUB_OWNER"]
    repo = env["GITHUB_REPO"]
    base_api = f"https://api.github.com/repos/{owner}/{repo}"
    headers = {
        "Authorization": f"Bearer {env['GITHUB_TOKEN']}",
        "Accept": "application/vnd.github+json",
    }

    # 若已存在同名 Tag 的 Release，先删除旧 Release 与旧 Tag 以便重新指向最新提交
    existing = requests.get(
        f"{base_api}/releases/tags/{tag}", headers=headers, timeout=20
    )
    if existing.status_code == 200:
        old_id = existing.json()["id"]
        print(f"\n♻️ 检测到 GitHub 已存在 {tag}，正在删除旧发行版以重新发布...")
        requests.delete(f"{base_api}/releases/{old_id}", headers=headers, timeout=20)
        requests.delete(f"{base_api}/git/refs/tags/{tag}", headers=headers, timeout=20)

    print("\n🚀 正在发布到 GitHub Releases...")
    resp = requests.post(
        f"{base_api}/releases",
        headers=headers,
        json={
            "tag_name": tag,
            "target_commitish": "main",
            "name": f"Aegis {tag}",
            "body": notes,
            "prerelease": is_prerelease,
        },
        timeout=30,
    )
    raise_with_detail(resp)
    release_id = resp.json()["id"]

    upload_url = (
        f"https://uploads.github.com/repos/{owner}/{repo}/releases/"
        f"{release_id}/assets?name={apk_name}"
    )
    with APK_PATH.open("rb") as f:
        up = requests.post(
            upload_url,
            headers={
                **headers,
                "Content-Type": "application/vnd.android.package-archive",
            },
            data=f,
            timeout=180,
        )
    raise_with_detail(up)
    print(f"✅ GitHub 发版成功: {up.json().get('browser_download_url')}")


def publish_gitee_and_clean_old(
        env: dict, tag: str, notes: str, is_prerelease: bool, apk_name: str
) -> str:
    owner = env["GITEE_OWNER"]
    repo = env["GITEE_REPO"]
    token = env["GITEE_TOKEN"]
    base_api = f"https://gitee.com/api/v5/repos/{owner}/{repo}"

    print("\n🧹 正在清理 Gitee 历史发行版中的旧 APK 附件与同名标签...")
    old_releases = requests.get(
        f"{base_api}/releases",
        params={"access_token": token, "page": 1, "per_page": 20},
        timeout=20,
    )
    raise_with_detail(old_releases)
    for rel in old_releases.json():
        rel_id = rel["id"]
        rel_tag = rel.get("tag_name", "")
        if rel_tag == tag:
            del_rel = requests.delete(
                f"{base_api}/releases/{rel_id}",
                params={"access_token": token},
                timeout=20,
            )
            if del_rel.status_code in (200, 204):
                print(f"   ♻️ 已删除 Gitee 同名旧发行版: {rel_tag}")
            continue

        files_resp = requests.get(
            f"{base_api}/releases/{rel_id}/attach_files",
            params={"access_token": token},
            timeout=20,
        )
        if files_resp.status_code != 200:
            continue
        for att in files_resp.json():
            att_name = att.get("name", "")
            if att_name.endswith(".apk"):
                del_resp = requests.delete(
                    f"{base_api}/releases/{rel_id}/attach_files/{att['id']}",
                    params={"access_token": token},
                    timeout=20,
                )
                if del_resp.status_code in (200, 204):
                    print(f"   🗑 已删除旧附件: [{rel_tag}] {att_name}")

    print("\n🚀 正在发布到 Gitee 发行版...")
    create_resp = requests.post(
        f"{base_api}/releases",
        json={
            "access_token": token,
            "tag_name": tag,
            "target_commitish": "main",
            "name": f"Aegis {tag}",
            "body": notes,
            "prerelease": is_prerelease,
        },
        timeout=30,
    )
    raise_with_detail(create_resp)
    new_rel_id = create_resp.json()["id"]

    with APK_PATH.open("rb") as f:
        up_resp = requests.post(
            f"{base_api}/releases/{new_rel_id}/attach_files",
            data={"access_token": token},
            files={"file": (apk_name, f, "application/vnd.android.package-archive")},
            timeout=180,
        )
    raise_with_detail(up_resp)
    download_url = up_resp.json().get("browser_download_url", "")
    print(f"✅ Gitee 发版成功！直接下载链接:\n   {download_url}")
    return download_url


def update_supabase_app_config(env: dict, version: str, download_url: str, notes: str):
    sb_url = env.get("SUPABASE_URL", "").rstrip("/")
    # 优先读取新版 SUPABASE_SECRET_KEY (sb_secret_...)，兼容旧版变量名
    sb_key = (
            env.get("SUPABASE_SECRET_KEY")
            or env.get("SUPABASE_SERVICE_ROLE_KEY")
            or ""
    ).strip()

    if not sb_url or not download_url:
        print("⚠️ 缺少 SUPABASE_URL 或下载链接为空，跳过 app_config 更新。")
        return
    if not sb_key:
        print("⚠️ 未在 .release.env 中配置 SUPABASE_SECRET_KEY，跳过 app_config 更新。")
        return

    print("\n☁️ 正在同步最新版本号与下载直链至 Supabase app_config...")
    headers = {
        "apikey": sb_key,
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates,return=minimal",
    }
    # 新版 sb_secret_ 密钥仅通过 apikey 鉴权；仅当使用旧版 eyJ... JWT 密钥时才附加 Bearer 头
    if sb_key.startswith("eyJ"):
        headers["Authorization"] = f"Bearer {sb_key}"

    resp = requests.post(
        f"{sb_url}/rest/v1/app_config",
        params={"on_conflict": "platform"},
        headers=headers,
        json={
            "key": "release_android",
            "platform": "android",
            "latest_version": version,
            "download_url": download_url,
            "release_notes": notes,
            "force_update": False,
            "enable_cloud_update": True,
        },
        timeout=20,
    )
    raise_with_detail(resp)
    print(f"✅ Supabase app_config 已更新为 v{version}")


def main():
    env = load_env()
    cur_base, cur_build = get_current_version()
    next_build = cur_build + 1
    print(f"📌 当前版本: {cur_base}+{cur_build}（本次构建号将自动递增为 +{next_build}）")

    if len(sys.argv) > 1 and sys.argv[1].strip():
        raw_ver = sys.argv[1].strip()
    else:
        raw_ver = input(
            f"📝 请输入新版本号（如 1.0.0-beta.3 或 1.0.0，直接回车默认 {cur_base}，输入 q 退出）: "
        ).strip()
        if raw_ver.lower() == "q":
            sys.exit("已取消发版。")

    target_ver = build_next_version(raw_ver, cur_base, next_build)

    default_notes = "优化了一些问题"
    if len(sys.argv) > 2 and sys.argv[2].strip():
        notes = sys.argv[2].strip()
    else:
        raw_notes = input(
            f"🗒 请输入更新说明（支持用 \\n 换行，直接回车使用默认）:\n   [{default_notes}]\n> "
        ).strip()
        notes = raw_notes.replace("\\n", "\n") if raw_notes else default_notes

    display_ver = target_ver.split("+")[0]
    tag = f"v{display_ver}"
    apk_name = f"Aegis-{tag}.apk"
    is_prerelease = any(k in display_ver.lower() for k in ("alpha", "beta", "gamma", "rc"))

    print("\n----------------------------------------")
    print(f"目标版本 : {target_ver} ({tag})")
    print(f"安装包名 : {apk_name}")
    print(f"预发布版 : {'是' if is_prerelease else '否'}")
    print(f"更新说明 :\n{notes}")
    print("----------------------------------------")
    confirm = input("确认写入版本号并开始打包发布吗？[Y/n]: ").strip().lower()
    if confirm not in ("", "y", "yes"):
        sys.exit("已取消发版。")

    sync_version_and_changelog(target_ver, notes)
    build_apk(env)
    push_git(tag)
    publish_github(env, tag, notes, is_prerelease, apk_name)
    gitee_url = publish_gitee_and_clean_old(env, tag, notes, is_prerelease, apk_name)
    update_supabase_app_config(env, target_ver, gitee_url, notes)
    print("\n🎉 全部流程执行完毕！")


if __name__ == "__main__":
    main()