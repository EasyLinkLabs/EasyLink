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
    result = subprocess.run(args, input=data or b"", capture_output=True, env=env, timeout=120)
    # Never relay subprocess output, command exceptions or untrusted API errors.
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


def preflight():
    account = gh_get("user")["login"]
    environment = gh_get(API)
    check(environment["name"] == ENVIRONMENT and
          (environment.get("deployment_branch_policy") or {}).get("custom_branch_policies"),
          "请先将签名环境的部署来源明确限制到 main 分支。")
    policy = gh_get(API + "/deployment-branch-policies?per_page=100")
    rules = policy["branch_policies"]
    check(policy["total_count"] == len(rules) == 1 and rules[0]["name"] == "main"
          and rules[0].get("type") == "branch", "只允许 main 分支，不能允许标签或其他分支。")
    # Filter the variable list inside gh. No unrelated values are displayed.
    switch = run(["gh", "api", "--hostname", "github.com", "--paginate",
                  f"repos/{REPO}/actions/variables?per_page=100", "--jq",
                  '.variables[] | select(.name == "ENABLE_ANDROID_SIGNING") | .value'])
    check(switch.strip().lower() in (b"", b"false"), "初始化仅适用于未开启签名的仓库。")
    return account, environment["id"]


def metadata():
    page = gh_get(API + "/secrets?per_page=100")
    rows = page["secrets"]
    check(page["total_count"] == len(rows), "无法检查全部环境密钥名称。")
    return {row["name"]: row["updated_at"] for row in rows if row["name"] in NAMES}


def upload(folder, secret):
    digest = verify(folder, secret)
    account, environment_id = preflight()
    receipt = folder / LOG
    previous = {}
    if receipt.exists():
        for line in receipt.read_text(encoding="utf-8").splitlines():
            env_id, pin, name, when = json.loads(line)
            check(env_id == environment_id and pin == digest and name in NAMES, "本地回执与目标不符。")
            previous[name] = when
    check(metadata() == previous, "已有密钥或远端状态与回执不符，禁止覆盖。请按 SIGNING.md 核查。")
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


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    actions = parser.add_subparsers(dest="action", required=True)
    for command in ("create", "backup", "verify", "upload"):
        part = actions.add_parser(command)
        part.add_argument("vault", type=Path)
        if command in ("create", "backup"):
            part.add_argument("offline_copy", type=Path)
    args = parser.parse_args()
    local_only()
    os.umask(0o077)
    new = args.action == "create"
    folder = directory(args.vault, new)
    if args.action in ("create", "backup"):
        other = directory(args.offline_copy, True)
        check(folder != other and folder not in other.parents, "请在另一份独立离线介质创建备份。")
        check((folder.parent if new else folder).stat().st_dev != other.parent.stat().st_dev,
              "备份必须位于独立的离线存储卷。")
        print(f"本地密钥库 {folder}，离线备份 {other}。请确认两者在不同的非同步介质上。")
        confirm("CREATE EasyLink" if new else "BACKUP EasyLink")
        secret = password(new)
        if new:
            folder.mkdir(mode=0o700)
            keytool(folder, secret, "-genkeypair", "-keyalg", "RSA", "-keysize", "3072",
                    "-keypass:env", "EL_STORE_PASSWORD", "-sigalg", "SHA256withRSA",
                    "-dname", "CN=EasyLinkLabs", "-validity", "12000")
            save(folder, PIN, fingerprint(folder, secret).encode("ascii"))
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
