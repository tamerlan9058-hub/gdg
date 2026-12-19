"""Tiny client for the MCP for Unity HTTP server (http://127.0.0.1:8080/mcp).

Usage:
  python unity_mcp.py tools                      # list tool names
  python unity_mcp.py schema <tool>              # print a tool's input schema
  python unity_mcp.py call <tool> '<json args>'  # call a tool, print text, save images
  python unity_mcp.py read <resource-uri>        # read a resource
Images returned by tools are saved to tools/shots as unity_<n>.png and their paths printed.
"""
import base64
import json
import os
import sys
import urllib.request

URL = "http://127.0.0.1:8080/mcp"
HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, "shots")
SESSION_FILE = os.path.join(SHOTS, "unity_mcp_session.txt")


def post(payload, session=None):
    headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    if session:
        headers["mcp-session-id"] = session
    req = urllib.request.Request(URL, data=json.dumps(payload).encode(), headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=600) as resp:
        sid = resp.headers.get("mcp-session-id")
        body = resp.read().decode("utf-8", "replace")
    messages = []
    for line in body.splitlines():
        if line.startswith("data:"):
            messages.append(json.loads(line[5:].strip()))
    if not messages and body.strip().startswith("{"):
        messages.append(json.loads(body))
    return sid, messages


def session():
    if os.path.exists(SESSION_FILE):
        return open(SESSION_FILE).read().strip()
    return new_session()


def new_session():
    sid, _ = post({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "1"}}})
    post({"jsonrpc": "2.0", "method": "notifications/initialized"}, sid)
    open(SESSION_FILE, "w").write(sid)
    return sid


def request(method, params):
    for attempt in range(2):
        sid = session() if attempt == 0 else new_session()
        try:
            _, messages = post({"jsonrpc": "2.0", "id": 2, "method": method, "params": params}, sid)
        except urllib.error.HTTPError as e:
            if attempt == 0:
                continue
            raise
        for m in messages:
            if m.get("id") == 2:
                if "error" in m and attempt == 0:
                    msg = json.dumps(m["error"])
                    if "session" in msg.lower():
                        continue
                return m
    return {}


def save_images(content):
    n = 0
    out = []
    for item in content:
        if item.get("type") == "image":
            while os.path.exists(os.path.join(SHOTS, f"unity_{n}.png")):
                n += 1
            path = os.path.join(SHOTS, f"unity_{n}.png")
            with open(path, "wb") as f:
                f.write(base64.b64decode(item["data"]))
            out.append(path)
        elif item.get("type") == "text":
            print(item["text"])
    for p in out:
        print("IMAGE:", p)


def main():
    cmd = sys.argv[1]
    if cmd == "tools":
        m = request("tools/list", {})
        for t in m.get("result", {}).get("tools", []):
            print(t["name"], "-", (t.get("description") or "").split("\n")[0][:150])
    elif cmd == "schema":
        m = request("tools/list", {})
        for t in m.get("result", {}).get("tools", []):
            if t["name"] == sys.argv[2]:
                print(t.get("description"))
                print(json.dumps(t.get("inputSchema"), indent=1, ensure_ascii=False))
    elif cmd == "call":
        args = json.loads(sys.argv[3]) if len(sys.argv) > 3 else {}
        m = request("tools/call", {"name": sys.argv[2], "arguments": args})
        if "error" in m:
            print("ERROR:", json.dumps(m["error"], ensure_ascii=False))
        else:
            res = m.get("result", {})
            save_images(res.get("content", []))
            if res.get("structuredContent") and not res.get("content"):
                print(json.dumps(res["structuredContent"], ensure_ascii=False)[:20000])
    elif cmd == "code":
        # C# from a file: python unity_mcp.py code snippet.cs
        code = open(sys.argv[2], encoding="utf-8").read()
        m = request("tools/call", {"name": "execute_code", "arguments": {"action": "execute", "code": code}})
        res = m.get("result", {})
        for item in res.get("content", []):
            if item.get("type") == "text":
                try:
                    data = json.loads(item["text"])
                    print(data.get("data", {}).get("result") if data.get("success") else json.dumps(data, ensure_ascii=False))
                except ValueError:
                    print(item["text"])
        if "error" in m:
            print("ERROR:", json.dumps(m["error"], ensure_ascii=False))
    elif cmd == "read":
        m = request("resources/read", {"uri": sys.argv[2]})
        for c in m.get("result", {}).get("contents", []):
            print(c.get("text", "")[:20000])
        if "error" in m:
            print("ERROR:", json.dumps(m["error"], ensure_ascii=False))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
