#!/usr/bin/env python3
import json, os, subprocess, urllib.parse, urllib.request

TOKEN = os.environ["TELEGRAM_TOKEN"]
CHAT = int(os.environ["TELEGRAM_CHAT_ID"])
URL = f"https://api.telegram.org/bot{TOKEN}/getUpdates"
REPORT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "report.sh")

with urllib.request.urlopen(
    URL, urllib.parse.urlencode({"offset": -1}).encode(), timeout=10
) as r:
    last = json.load(r)["result"]

offset = last[-1]["update_id"] + 1 if last else 0
while True:
    body = urllib.parse.urlencode(
        {"offset": offset, "timeout": 50, "allowed_updates": json.dumps(["message"])}
    ).encode()
    # client timeout must exceed Telegram's long-poll timeout
    with urllib.request.urlopen(URL, body, timeout=60) as r:
        updates = json.load(r)["result"]
    for u in updates:
        offset = u["update_id"] + 1
        m = u.get("message", {})
        if (
            m.get("chat", {}).get("id") == CHAT
            and m.get("text", "").split("@")[0] == "/report"
        ):
            subprocess.run([REPORT], timeout=120)
