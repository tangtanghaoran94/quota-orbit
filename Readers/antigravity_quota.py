"""Read the signed-in account's quota through Google's read-only Antigravity CLI command."""

import datetime
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time


def find_cli():
    here = Path(__file__).resolve().parent
    paths = [
        Path.home() / "Library/Application Support/QuotaOrbit/agy",
        here.parent / "Helpers" / "agy",
        here / "agy",
        here / "antigravity-cli" / "agy",
        Path.home() / ".local/bin/agy",
        Path("/opt/homebrew/bin/agy"),
        Path("/usr/local/bin/agy"),
    ]
    installed = shutil.which("agy")
    if installed:
        paths.append(Path(installed))
    return next((path for path in paths if path.is_file() and os.access(path, os.X_OK)), None)


def timestamp(value):
    if not isinstance(value, str):
        return None
    try:
        instant = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
        return int(instant.timestamp()) if instant.tzinfo else None
    except (ValueError, OverflowError, OSError):
        return None


def quota_items(payload):
    command = payload.get("command", {})
    if payload.get("status") != "SUCCESS" or command.get("name") not in ("usage", "quota"):
        return []
    data = command.get("data", {})
    by_window = {"5h": [], "weekly": [], "other": []}
    for group in data.get("groups", []):
        name = group.get("name", "").strip()
        if not name:
            continue
        short = {"Gemini Models": "Gemini", "Claude and GPT models": "Claude / GPT"}.get(name, name)
        members = group.get("description", "").strip()
        prefix = "Models within this group: "
        if members.startswith(prefix):
            members = "共享此额度的模型：" + members[len(prefix):]
        for bucket in group.get("buckets", []):
            window = bucket.get("window") or bucket.get("name")
            identifier = bucket.get("id") or window
            if not identifier or not window:
                continue
            title = {"5h": "5 小时", "weekly": "每周"}.get(window, bucket.get("name") or window)
            value = bucket.get("remaining_fraction")
            percent = None
            detail = members
            if bucket.get("disabled"):
                detail = "此额度窗口已停用。" + detail
            elif type(value) in (float, int) and math.isfinite(value) and 0 <= value <= 1:
                percent = round(100 * value, 2)
            elif isinstance(bucket.get("remaining_amount"), (float, int)):
                detail = "剩余额度 {}。".format(bucket["remaining_amount"]) + detail
            else:
                detail = "服务端暂未给出剩余比例。" + detail
            items = by_window.get(window, by_window["other"])
            items.append({"id": name + "/" + identifier, "label": short + " · " + title,
                          "percent": percent, "resetAt": timestamp(bucket.get("reset_time")),
                          "detail": detail})
    return by_window["5h"] + by_window["weekly"] + by_window["other"]


def quota():
    result = {"provider": "Antigravity", "status": "unavailable", "message": "",
              "observedAt": None, "items": []}
    cli = find_cli()
    if not cli:
        result["message"] = "未找到 Antigravity 配额查询工具。"
        return result
    try:
        with tempfile.TemporaryDirectory(prefix="quota-query-") as cwd:
            opts = dict(stdin=subprocess.DEVNULL, capture_output=True, cwd=cwd)
            version = subprocess.run([str(cli), "--version"], timeout=6, **opts)
            number = re.search(rb"\b(\d+)\.(\d+)\.(\d+)\b", version.stdout)
            if not number or tuple(map(int, number.groups())) < (1, 1, 11):
                result["message"] = "需要 Antigravity CLI 1.1.11 或更高版本以只读查询额度。"
                return result
            proc = subprocess.run([str(cli), "-p", "/usage", "--output-format", "json"],
                                  timeout=25, **opts)
        if proc.returncode != 0:
            if re.search(rb"authenticat|sign[ -]?in|login|not logged", proc.stderr + proc.stdout, re.I):
                result["message"] = "请在 Antigravity CLI 登录与桌面端相同的账号。"
            else:
                result["message"] = "Antigravity 暂时无法连接额度服务。"
            return result
        items = quota_items(json.loads(proc.stdout))
        if not items:
            result["message"] = "Antigravity 尚未返回模型组额度。"
            return result
        result.update(status="ok", message="同组模型共享额度", observedAt=int(time.time()), items=items)
    except subprocess.TimeoutExpired:
        result["message"] = "Antigravity 额度查询超时。"
    except (OSError, ValueError, AttributeError, TypeError):
        result["message"] = "Antigravity 额度暂时无法读取。"
    return result


if __name__ == "__main__":
    print(json.dumps(quota(), ensure_ascii=False, allow_nan=False))
