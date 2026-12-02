#!/usr/bin/env python3
"""Read the signed-in Codex account's rate-limit buckets over local app-server stdio."""

import json
import os
from pathlib import Path
import selectors
import shutil
import subprocess
import time


class QuotaUnavailable(Exception):
    pass


def find_cli():
    for path in (
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/Applications/Codex.app/Contents/Resources/codex",
        shutil.which("codex"),
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex",
        Path.home() / ".local/bin/codex",
    ):
        if path and os.path.isfile(path) and os.access(path, os.X_OK):
            return str(path)
    raise QuotaUnavailable("未找到 Codex 客户端")


def read_limits():
    cli = find_cli()
    env = os.environ.copy()
    env["PATH"] = str(Path(cli).parent) + os.pathsep + env.get("PATH", os.defpath)
    proc = subprocess.Popen(
        [cli, "app-server", "--listen", "stdio://"],
        cwd="/", env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )

    def send(message):
        proc.stdin.write(json.dumps(message).encode() + b"\n")
        proc.stdin.flush()

    pending = bytearray()

    def request(selector, request_id, method, params, deadline):
        send({"id": request_id, "method": method, "params": params})
        while time.monotonic() < deadline:
            while b"\n" in pending:
                split = pending.index(b"\n")
                line = pending[:split]
                del pending[:split + 1]
                if not line.strip():
                    continue
                message = json.loads(line)
                if message.get("id") == request_id:
                    if not isinstance(message.get("result"), dict):
                        raise QuotaUnavailable("无法读取额度，请检查 Codex 登录状态和网络")
                    return message["result"]
            if not selector.select(max(0, deadline - time.monotonic())):
                break
            chunk = os.read(proc.stdout.fileno(), 65536)
            if not chunk:
                raise QuotaUnavailable("Codex 已断开连接")
            pending.extend(chunk)
        raise QuotaUnavailable("Codex 额度读取超时")

    try:
        with selectors.DefaultSelector() as selector:
            selector.register(proc.stdout, selectors.EVENT_READ)
            deadline = time.monotonic() + 18
            request(selector, 1, "initialize", {
                "clientInfo": {"name": "quota_desk", "title": "Quota Desk", "version": "1.0"}
            }, deadline)
            send({"method": "initialized", "params": {}})
            limits = request(selector, 2, "account/rateLimits/read", {}, deadline)
            # The catalog is optional. Never discard a valid allowance if listing models fails.
            names = []
            params = {"includeHidden": False, "limit": 100}
            catalog_deadline = min(deadline, time.monotonic() + 2.5)
            try:
                for request_id in range(3, 7):
                    page = request(selector, request_id, "model/list", params, catalog_deadline)
                    for model in page.get("data") or []:
                        if not isinstance(model, dict) or model.get("hidden"):
                            continue
                        name = model.get("displayName") or model.get("model")
                        if isinstance(name, str) and name.strip() and name.strip() not in names:
                            names.append(name.strip())
                    cursor = page.get("nextCursor")
                    if not cursor or cursor == params.get("cursor"):
                        break
                    params["cursor"] = cursor
            except (QuotaUnavailable, OSError, ValueError):
                pass
            return limits, names
    finally:
        proc.stdin.close()
        proc.terminate()
        try:
            proc.wait(timeout=1)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        proc.stdout.close()


def window_name(minutes, slot):
    if type(minutes) is int and minutes > 0:
        if minutes % 1440 == 0:
            return f"{minutes // 1440} 天"
        if minutes % 60 == 0:
            return f"{minutes // 60} 小时"
        return f"{minutes} 分钟"
    return "主窗口" if slot == "primary" else "次窗口"


def display_limits(result, models=()):
    single = result.get("rateLimits") or {}
    buckets = result.get("rateLimitsByLimitId") or {single.get("limitId") or "codex": single}
    items = []
    for bucket_id, bucket in buckets.items():
        if not isinstance(bucket, dict):
            continue
        name = bucket.get("limitName") or bucket.get("normalModelSlug")
        if not name:
            name = "共享" if bucket_id == "codex" else bucket_id
        for slot in ("primary", "secondary", "individualLimit"):
            window = bucket.get(slot)
            if not isinstance(window, dict):
                continue
            is_spend = slot == "individualLimit"
            value = window.get("remainingPercent" if is_spend else "usedPercent")
            if type(value) not in (int, float) or not 0 <= value <= 100:
                continue
            period = "个人消费限额" if is_spend else window_name(window.get("windowDurationMins"), slot)
            reset = window.get("resetsAt")
            detail = f"Codex {name}额度 · {period}"
            if models and bucket_id == "codex" and not bucket.get("normalModelSlug") and not is_spend:
                detail += " · 当前可选模型 " + "、".join(models) + "。客户端按额度池统计。"
            items.append({
                "id": f"{bucket_id}/{slot}",
                "label": f"{name} · {period}",
                "percent": value if is_spend else 100 - value,
                "resetAt": reset if type(reset) is int and reset > 0 else None,
                "detail": detail,
            })
    if not items:
        raise QuotaUnavailable("当前 Codex 账户未返回额度百分比")
    return {
        "provider": "Codex", "status": "ok", "observedAt": int(time.time()),
        "message": "普通额度当前不可用" if result.get("ordinaryUsageAllowed") is False else "",
        "items": items,
    }


def main():
    try:
        result = display_limits(*read_limits())
    except (QuotaUnavailable, ValueError, OSError) as err:
        message = str(err) if isinstance(err, QuotaUnavailable) else "Codex 额度读取失败"
        result = {"provider": "Codex", "status": "unavailable", "message": message,
                  "observedAt": None, "items": []}
    print(json.dumps(result, ensure_ascii=False, allow_nan=False))


if __name__ == "__main__":
    main()
