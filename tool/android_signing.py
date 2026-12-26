"""Interactive, local-only Android signing setup. No key is created on import."""
import argparse
import base64
import getpass
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import warnings

REPO = "EasyLinkLabs/EasyLink"
ENVIRONMENT = "android-signing"
API = f"repos/{REPO}/environments/{ENVIRONMENT}"
SWITCH = "ENABLE_ANDROID_SIGNING"
ALIAS = "easylink-release"
STORE = "EasyLink.p12"
PIN = "certificate.sha256"
LOG = "uploaded.jsonl"  # Public receipt only. Never store values or passwords.
NAMES = ("ANDROID_CERT_SHA256", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD",
         "ANDROID_STORE_PASSWORD", "ANDROID_KEYSTORE_BASE64")


class Stop(Exception):
    """A message safe to show even on a shared terminal."""


def check(condition, message):
    if not condition:
        raise Stop(message)


def local_only():
    remote = ("CI", "GITHUB_ACTIONS", "CODESPACES", "SSH_CONNECTION", "SSH_CLIENT",
              "CODEX_ENVIRONMENT_ID", "CODEX_CAAS_SESSION_ID", "CODEX_CI", "CLOUD_SHELL")
    check(not any(os.environ.get(k) for k in remote), "只在本人控制的本地设备上使用。")
    check(all(stream.isatty() for stream in (sys.stdin, sys.stdout, sys.stderr)),
          "需要本地交互终端，不支持重定向或无人值守运行。")


def confirm(expected):
    check(input(f"确认后输入 {expected}\n> ").strip() == expected, "已取消。")


def password(new=False):
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        value = getpass.getpass("输入密码管理器中保存的密钥库口令（不回显） ")
        check(len(value) >= 20 and all(33 <= ord(c) <= 126 for c in value),
              "请使用至少 20 位无空格的可打印 ASCII 随机口令。")
        if new:
            check(getpass.getpass("重复口令 ") == value, "口令不一致。")
    return value


def directory(path, new=False):
    check(path.is_absolute() and not path.is_symlink(), "请使用绝对路径，不能是符号链接。")
    resolved = path.resolve()
    check(not any((base / ".git").exists() for base in (resolved, *resolved.parents)),
          "不能使用 Git 工作区中的路径。")
    if new:
        check(resolved.parent.is_dir() and not resolved.exists(),
              "目标必须是不存在的新目录，父目录需事先存在。")
    else:
        check(resolved.is_dir(), "找不到密钥库目录。")
        for name in (STORE, PIN, LOG):
            item = resolved / name
            check(not item.is_symlink() and
                  (not item.exists() or (item.is_file() and item.stat().st_nlink == 1)),
                  "密钥库目录中存在链接或异常文件，已停止。")
    return resolved


def run(args, *, data=None, extra=None):
    env = dict(os.environ)
    for key in ("GH_DEBUG", "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS"):
        env.pop(key, None)
    env.update(GH_HOST="github.com", GH_PROMPT_DISABLED="1", GH_NO_UPDATE_NOTIFIER="1")
    env.update(extra or {})
    try:
        result = subprocess.run(args, input=data or b"", capture_output=True, env=env, timeout=120)
    except FileNotFoundError:
        raise Stop("找不到 keytool，请按 NATIVE.md 安装 JDK 并将其 bin 目录加入 PATH。" if args[0] == "keytool"
                   else "找不到 GitHub CLI，请先安装 gh 并执行 gh auth login。") from None
    # Never relay subprocess output, command exceptions or untrusted API errors.
    if args[0] == "gh" and result.returncode and b"403" in result.stderr:
        raise Stop("GitHub 拒绝访问（403）。请用 gh auth status 检查仓库管理员账号及组织授权。"
                   "需有管理环境、环境密钥和 Actions 仓库变量的权限。"
                   "保留本地文件，核对已写入项，授权后用原目录继续。")
    check(result.returncode == 0,
          "keytool 失败，请核对 JDK、目录或口令。" if args[0] == "keytool" else
          "GitHub 操作失败，请检查 gh 登录、环境和权限，再核对已写入项。")
    return result.stdout


def keytool(folder, secret, action, *args):
    return run(["keytool", action, "-keystore", str(folder / STORE), "-storetype", "PKCS12",
                "-alias", ALIAS, "-storepass:env", "EL_STORE_PASSWORD", *args],
               extra={"EL_STORE_PASSWORD": secret})


def fingerprint(folder, secret):
    # A successful CSR operation proves the backup contains a usable private key.
    # Its output stays in memory and is never submitted to a certificate authority.
    keytool(folder, secret, "-certreq")
    return hashlib.sha256(keytool(folder, secret, "-exportcert")).hexdigest()


def verify(folder, secret):
    digest = fingerprint(folder, secret)
    check((folder / PIN).read_text(encoding="ascii").strip() == digest, "证书指纹不同，已停止。")
    print(f"已验证 {folder}，公开证书 SHA-256 为 {digest}")
    return digest


def save(folder, name, data):
    with (folder / name).open("xb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def backup(folder, other, secret):
    pinned = verify(folder, secret)
    other.mkdir(mode=0o700)
    save(other, STORE, (folder / STORE).read_bytes())
    save(other, PIN, pinned.encode("ascii"))
    verify(other, secret)


def gh_get(path):
    return json.loads(run(["gh", "api", "--hostname", "github.com", "--method", "GET", path]))


def signing_switch():
    # Filter in gh to avoid collecting unrelated variable values.
    switch = run(["gh", "api", "--hostname", "github.com", "--paginate",
                  f"repos/{REPO}/actions/variables?per_page=100", "--jq",
                  f'.variables[] | select(.name == "{SWITCH}") | .value'])
    return switch.strip().lower()


def check_disabled():
    check(signing_switch() in (b"", b"false"), "签名已启用或开关值异常，请核对仓库变量，不要重新生成密钥。")


def preflight(*, enabled=False):
    account = gh_get("user")["login"]
    environment = gh_get(API)
    branch_policy = environment.get("deployment_branch_policy") or {}
    check(environment["name"] == ENVIRONMENT and branch_policy.get("custom_branch_policies")
          and not branch_policy.get("protected_branches"),
          "请先将签名环境的部署来源明确限制到 main 分支。")
    policy = gh_get(API + "/deployment-branch-policies?per_page=100")
    rules = policy["branch_policies"]
    check(policy["total_count"] == len(rules) == 1 and rules[0]["name"] == "main"
          and rules[0].get("type") == "branch", "只允许 main 分支，不能允许标签或其他分支。")
    if enabled:
        check(signing_switch() == b"true", "未确认签名开关状态，请核对仓库变量后再构建。")
    else:
        check_disabled()
    return account, environment["id"]


def admin():
    repo = gh_get(f"repos/{REPO}")
    check(repo["full_name"] == REPO and repo["default_branch"] == "main" and repo["permissions"]["admin"],
          "请确认登录的是 EasyLinkLabs/EasyLink 管理员账号，仓库的默认分支应为 main。")
    return gh_get("user")["login"], repo["id"]


def environment_exists():
    page = gh_get(f"repos/{REPO}/environments?per_page=100")
    check(page["total_count"] == len(page["environments"]), "无法检查全部环境，已停止。")
    return any(e["name"].lower() == ENVIRONMENT for e in page["environments"])


def prepare_environment():
    owner = admin()
    print(f"当前账号 {owner[0]}，目标仓库 github.com/{REPO}。请暂停其他管理员的并行修改。")
    check_disabled()
    if not environment_exists():
        print(f"将创建空环境 {ENVIRONMENT}，仅允许 main 分支部署。请确认尚未使用过正式安卓密钥。")
        confirm("CREATE android-signing")
        check(admin() == owner and not environment_exists(), "账号、仓库或环境已变化，已停止。")
        check_disabled()
        # GitHub PUT is an upsert. Never issue it on errors or an existing environment.
        policy = {"protected_branches": False, "custom_branch_policies": True}
        run(["gh", "api", "--hostname", "github.com", "--method", "PUT", API, "--input", "-"],
            data=json.dumps({"deployment_branch_policy": policy}).encode())
        run(["gh", "api", "--hostname", "github.com", "--method", "POST",
             API + "/deployment-branch-policies", "-f", "type=branch", "-f", "name=main"])
    target = preflight()
    check(target[0] == owner[0] and admin() == owner, "账号或仓库已变化，已停止。")
    return target


def metadata():
    page = gh_get(API + "/secrets?per_page=100")
    rows = page["secrets"]
    check(page["total_count"] == len(rows), "无法检查全部环境密钥名称。")
    return {row["name"]: row["updated_at"] for row in rows if row["name"] in NAMES}


def receipts(folder, environment_id, digest):
    receipt = folder / LOG
    previous = {}
    if receipt.exists():
        for line in receipt.read_text(encoding="utf-8").splitlines():
            env_id, pin, name, when = json.loads(line)
            check(env_id == environment_id and pin == digest and name in NAMES and name not in previous,
                  "本地回执与目标不符。")
            previous[name] = when
    check(metadata() == previous, "已有密钥或远端状态与回执不符，禁止覆盖。请按 SIGNING.md 核查。")
    return previous


def upload(folder, secret, target=None):
    digest = verify(folder, secret)
    account, environment_id = preflight()
    check(target is None or target == (account, environment_id), "账号或环境已变化，已停止。")
    receipt = folder / LOG
    previous = receipts(folder, environment_id, digest)
    pending = [name for name in NAMES if name not in previous]
    if not pending:
        print("全部名称和更新时间与回执一致，未写入。")
        return
    encoded = base64.b64encode((folder / STORE).read_bytes())
    check(len(encoded) <= 48 * 1024, "密钥库编码后超过 GitHub 限制。")
    values = {
        "ANDROID_CERT_SHA256": digest.encode(),
        "ANDROID_KEY_ALIAS": ALIAS.encode(),
        "ANDROID_KEY_PASSWORD": secret.encode(),
        "ANDROID_STORE_PASSWORD": secret.encode(),
        "ANDROID_KEYSTORE_BASE64": encoded,
    }
    print(f"账号 {account} 将向 github.com/{REPO} 的 {ENVIRONMENT} 加密写入 {', '.join(pending)}。")
    print("确认已离线验证备份、独立保存口令、暂停其他管理员写入，并核对此证书指纹。")
    confirm(f"UPLOAD {digest}")
    check(preflight() == (account, environment_id), "账号或签名环境已变化，已停止。")
    for name in pending:
        # GitHub's secret API is an upsert. Recheck metadata before every write,
        # and fail closed on an interrupted write without a matching receipt.
        check(metadata() == previous, "环境密钥发生变化，已停止。")
        run(["gh", "secret", "set", name, "--env", ENVIRONMENT, "--repo", f"github.com/{REPO}"],
            data=values[name])
        current = metadata()
        check(name in current and current == {**previous, name: current[name]}, "状态不明确，请人工核查。")
        with receipt.open("a", encoding="utf-8") as log:
            print(json.dumps([environment_id, digest, name, current[name]]), file=log)
            log.flush()
            os.fsync(log.fileno())
        print(f"已登记 {name}")
        previous = current
    print("已完成密钥登记。签名开关仍关闭，按 SIGNING.md 执行后续核验。")


def separate_volumes(folder, other):
    check(folder != other and folder not in other.parents and other not in folder.parents,
          "请在另一份独立离线介质创建备份。")
    source = folder if folder.exists() else folder.parent
    dest = other if other.exists() else other.parent
    check(source.stat().st_dev != dest.stat().st_dev, "备份必须位于独立的离线存储卷。")


def create_vault(folder, secret):
    folder.mkdir(mode=0o700)
    keytool(folder, secret, "-genkeypair", "-keyalg", "RSA", "-keysize", "3072",
            "-keypass:env", "EL_STORE_PASSWORD", "-sigalg", "SHA256withRSA",
            "-dname", "CN=EasyLinkLabs", "-validity", "12000")
    save(folder, PIN, fingerprint(folder, secret).encode("ascii"))


def ask_directory(label):
    location = input(label + "（粘贴完整路径，不用提前创建目标子目录）\n> ").strip()
    if location.startswith('"') and location.endswith('"'):
        location = location[1:-1]
    path = Path(location)
    check(path.is_absolute(), "需要完整路径，例如 /Users/me/private/release 或 C:\\Users\\me\\release。")
    return directory(path, new=not path.exists())


def activate(folder, digest, target):
    print(f"最后一步。将在 github.com/{REPO} 开启安卓固定签名，后续构建会使用此证书。")
    print(f"公开指纹 {digest}。如与已记录的指纹不符，请立即取消。")
    confirm("ENABLE EasyLink")
    check(preflight() == target, "账号或签名环境已变化，未启动签名。")
    check(set(receipts(folder, target[1], digest)) == set(NAMES), "缺少密钥回执，未启动签名。")
    run(["gh", "variable", "set", SWITCH, "--repo", f"github.com/{REPO}", "--body", "true"])
    check(signing_switch() == b"true", "未确认签名开关状态，请核对仓库变量后再构建。")
    print(f"已确认 {SWITCH}=true。尚未构建或发布。")


def offer_build(folder, digest, target):
    print(f"查看进度或稍后手动构建 https://github.com/{REPO}/actions/workflows/build.yml")
    print("可选操作。立即在 main 运行 Build APK and Windows EXE。"
          "构建、签名和验证通过且版本递增后，工作流会自动公开发布。")
    if input("确认构建并允许发布请输入 BUILD EasyLink，直接回车跳过。\n> ").strip() != "BUILD EasyLink":
        print("已跳过构建。")
        return
    check(preflight(enabled=True) == target, "账号或签名环境已变化，已停止。")
    check(set(receipts(folder, target[1], digest)) == set(NAMES), "密钥回执不完整，未请求构建。")
    run(["gh", "workflow", "run", "build.yml", "--ref", "main", "--repo", f"github.com/{REPO}"])
    print("已请求构建。请打开上方链接查看结果，发布后核对签名证书指纹。")


def setup():
    print("1/4 检查 GitHub 权限。仅适用于首次签名或继续本工具的未完成设置。")
    print("已发布正式签名包的项目请继续使用原密钥，不要换证。")
    run(["keytool", "-help"])
    target = prepare_environment()
    existing = metadata()
    print("2/4 准备私有目录与独立加密备份盘。不要使用云同步目录。中断后填写原来的两条路径。")
    folder = ask_directory("本机密钥库目录")
    new = not folder.exists()
    check(not (new and existing), "远端已存在签名项，请改用原密钥库和上传回执。")
    other = ask_directory("离线备份盘中的备份目录")
    separate_volumes(folder, other)
    check(not (new and other.exists()), "备份目录已存在，不会生成新密钥或覆盖备份。")
    print(f"密钥库 {folder}\n备份 {other}")
    print("现在断开网络再继续。请用密码管理器保存至少 20 位随机口令，不要与备份盘放在一起。")
    confirm("CREATE EasyLink" if new else "VERIFY EasyLink")
    secret = password(new)
    if new:
        create_vault(folder, secret)
    if not other.exists():
        backup(folder, other, secret)
    digest = verify(folder, secret)
    print("3/4 请弹出备份盘再重新插入，确保仍使用同一路径。将上方公开指纹单独保存。")
    confirm("CHECK BACKUP")
    separate_volumes(folder, directory(other))
    check(verify(other, secret) == digest and
          (folder / STORE).read_bytes() == (other / STORE).read_bytes(), "两份密钥库不一致，未上传。")
    print("4/4 备份已验证。请弹出离线盘并恢复联网。仅上传到指定 GitHub 环境，授权签名任务可使用密钥。")
    confirm("ONLINE")
    check(verify(directory(folder), secret) == digest, "密钥库变化，未上传。")
    upload(folder, secret, target)
    activate(folder, digest, target)
    offer_build(folder, digest, target)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("setup", help="首次设置或继续上次未完成的设置")
    for command in ("create", "backup", "verify", "upload"):
        part = actions.add_parser(command)
        part.add_argument("vault", type=Path)
        if command in ("create", "backup"):
            part.add_argument("offline_copy", type=Path)
    args = parser.parse_args()
    local_only()
    os.umask(0o077)
    if args.action == "setup":
        setup()
        return
    new = args.action == "create"
    folder = directory(args.vault, new)
    if args.action in ("create", "backup"):
        other = directory(args.offline_copy, True)
        separate_volumes(folder, other)
        print(f"本地密钥库 {folder}，离线备份 {other}。请确认两者在不同的非同步介质上。")
        confirm("CREATE EasyLink" if new else "BACKUP EasyLink")
        secret = password(new)
        if new:
            create_vault(folder, secret)
        backup(folder, other, secret)
    elif args.action == "verify":
        verify(folder, password())
    else:
        upload(folder, password())


if __name__ == "__main__":
    try:
        main()
    except Stop as exc:
        sys.exit(str(exc))
    except (EOFError, KeyboardInterrupt, getpass.GetPassWarning, OSError, ValueError,
            KeyError, TypeError, subprocess.SubprocessError):
        sys.exit("操作中断。保留已有文件，核对本地回执与远端状态后按 SIGNING.md 恢复。")
