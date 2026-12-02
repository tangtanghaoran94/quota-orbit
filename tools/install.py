"""为当前 macOS 用户构建并安装桌面额度仪表。"""

import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys


LABEL = "local.quota-orbit.desktop"
APP_NAME = "额度仪表.app"


def reader_path():
    # Finder 启动的进程不会读取用户的交互式 shell 配置。
    directories = []
    for name in ("codex", "agy", "node"):
        command = shutil.which(name)
        if command and os.path.isabs(command):
            directories.append(os.path.dirname(command))
    directories.extend([str(Path.home() / ".local/bin"), "/opt/homebrew/bin",
                        "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    return os.pathsep.join(dict.fromkeys(directories))


def install():
    if os.getuid() == 0:
        raise SystemExit("请用自己的 Mac 账号运行安装脚本，无需 sudo。")
    project = Path(__file__).resolve().parent.parent
    app = Path.home() / "Applications" / APP_NAME
    agent = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
    domain = "gui/" + str(os.getuid())
    if os.path.lexists(app) or os.path.lexists(agent):
        raise SystemExit(f"已有安装文件。本次安装已停止。\n应用位置：{app}\n登录启动项：{agent}")
    loaded = subprocess.run(["/bin/launchctl", "print", domain + "/" + LABEL],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if loaded.returncode == 0:
        raise SystemExit("当前账号已加载额度仪表的登录启动项。")

    print("正在从源码构建额度仪表…", flush=True)
    subprocess.run(["/bin/zsh", str(project / "build.zsh")], check=True)
    source = project / "build" / APP_NAME
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(source)], check=True)
    app.parent.mkdir(parents=True, exist_ok=True)
    agent.parent.mkdir(parents=True, exist_ok=True)
    app.mkdir()
    created_agent = False
    try:
        shutil.copytree(source, app, dirs_exist_ok=True, symlinks=True)
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
        with agent.open("xb") as stream:
            created_agent = True
            plistlib.dump({
                "Label": LABEL,
                "ProgramArguments": [str(app / "Contents/MacOS/QuotaOrbit")],
                "LimitLoadToSessionType": "Aqua",
                "RunAtLoad": True,
                "EnvironmentVariables": {"PATH": reader_path()},
            }, stream)
        subprocess.run(["/bin/launchctl", "bootstrap", domain, str(agent)], check=True)
    except BaseException:
        if created_agent:
            agent.unlink()
        shutil.rmtree(app)
        raise
    print(f"已安装并启动，登录 Mac 时会自动显示。\n{app}")


if __name__ == "__main__":
    try:
        install()
    except (OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"安装未完成。{error}")
