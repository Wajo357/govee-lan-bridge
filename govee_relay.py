#!/usr/bin/env python3
import json
import os
import socket
import threading
import time
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

MCAST_GROUP = "239.255.255.250"
SCAN_PORT = 4001
LISTEN_PORT = 4002
CMD_PORT = 4003
HTTP_PORT = 5056
DEVICE_STALE_AFTER = 10.0
SECRETS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "govee_secrets.json")
GOVEE_API_BASE = "https://" + "openapi.api." + "govee" + ".com/router/api/v1"

devices = {}
scene_catalog = {}
lock = threading.Lock()

def load_api_key():
    if os.environ.get("GOVEE_API_KEY"):
        return os.environ["GOVEE_API_KEY"].strip()
    try:
        with open(SECRETS_PATH, "r", encoding="utf-8") as f:
            return str(json.load(f).get("api_key", "")).strip()
    except Exception:
        return ""

def govee_api_request(path, payload=None):
    api_key = load_api_key()
    if not api_key:
        return None
    headers = {"Govee-API-Key": api_key, "Content-Type": "application/json"}
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(GOVEE_API_BASE + path, data=data, headers=headers, method="POST" if data else "GET")
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))

def refresh_scene_catalog():
    api_key = load_api_key()
    if not api_key:
        return
    try:
        devs = govee_api_request("/user/devices")
        if not devs or not isinstance(devs.get("data"), list):
            return
        new_catalog = {}
        for d in devs["data"]:
            sku = d.get("sku")
            dev_id = d.get("device")
            if not sku or not dev_id:
                continue
            entries = {}
            for instance_name, path in [("lightScene", "/device/scenes"), ("diyScene", "/device/diy-scenes")]:
                try:
                    res = govee_api_request(path, {"requestId": str(uuid.uuid4()), "payload": {"sku": sku, "device": dev_id}})
                    caps = (res or {}).get("payload", {}).get("capabilities", [])
                    for cap in caps:
                        for opt in cap.get("parameters", {}).get("options", []):
                            name = str(opt.get("name", "")).strip()
                            if name:
                                entries[name.lower()] = {
                                    "name": name,
                                    "instance": instance_name,
                                    "value": opt.get("value"),
                                }
                except Exception:
                    pass
            new_catalog[dev_id.upper()] = {"sku": sku, "device": dev_id, "scenes": entries}
        with lock:
            scene_catalog.clear()
            scene_catalog.update(new_catalog)
    except Exception:
        pass

def trigger_cloud_scene(ip, scene_query):
    query = str(scene_query or "").strip()
    if not query:
        return False, "Empty scene name"
    with lock:
        dev_entry = devices.get(ip, {})
        mac = str(dev_entry.get("device", "")).upper()
        cat = scene_catalog.get(mac) or (next(iter(scene_catalog.values())) if len(scene_catalog) == 1 else None)
    match = None
    if cat:
        match = cat["scenes"].get(query.lower()) or next((v for k, v in cat["scenes"].items() if query.lower() in k), None)
    if not match:
        refresh_scene_catalog()
        with lock:
            cat = scene_catalog.get(mac) or (next(iter(scene_catalog.values())) if len(scene_catalog) == 1 else None)
        if cat:
            match = cat["scenes"].get(query.lower()) or next((v for k, v in cat["scenes"].items() if query.lower() in k), None)
    if not match:
        return False, f"Scene '{query}' not found"
    payload = {
        "requestId": str(uuid.uuid4()),
        "payload": {
            "sku": cat["sku"],
            "device": cat["device"],
            "capability": {
                "type": "devices.capabilities.dynamic_scene",
                "instance": match["instance"],
                "value": match["value"],
            },
        },
    }
    try:
        res = govee_api_request("/device/control", payload)
        ok = (res or {}).get("code") == 200
        if ok:
            with lock:
                if ip in devices:
                    devices[ip]["active_scene"] = match["name"]
        return ok, match["name"]
    except Exception as e:
        return False, str(e)

def discovery_beacon():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("0.0.0.0", 5057))
    while True:
        try:
            raw, addr = sock.recvfrom(1024)
            if b"GOVEE_RELAY_DISCOVER" in raw:
                sock.sendto(b"GOVEE_RELAY_HERE", addr)
        except Exception:
            time.sleep(0.2)

def udp_listener():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("0.0.0.0", LISTEN_PORT))
    while True:
        try:
            raw, addr = sock.recvfrom(4096)
            src_ip = addr[0]
            payload = json.loads(raw.decode("utf-8", errors="ignore"))
            msg = payload.get("msg", {})
            cmd = msg.get("cmd")
            data = msg.get("data", {})
            if not isinstance(data, dict):
                continue
            with lock:
                if cmd == "scan":
                    ip = data.get("ip") or src_ip
                    dev_id = data.get("device") or ip
                    entry = devices.setdefault(ip, {"ip": ip, "device": dev_id, "sku": "Light", "state": {}})
                    entry["device"] = dev_id
                    if data.get("sku"):
                        entry["sku"] = data["sku"]
                    entry["last_seen"] = time.time()
                elif cmd == "devStatus":
                    entry = devices.setdefault(src_ip, {"ip": src_ip, "device": src_ip, "sku": "Light", "state": {}})
                    entry["state"] = data
                    c = data.get("color") or {}
                    if (c.get("r", 0) + c.get("g", 0) + c.get("b", 0)) > 0 or data.get("colorTemInKelvin", 0) > 0 or not data.get("onOff"):
                        entry.pop("active_scene", None)
                    entry["last_seen"] = time.time()
        except Exception:
            time.sleep(0.2)

def trigger_scan_and_polls():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
    scan_msg = json.dumps({"msg": {"cmd": "scan", "data": {"account_topic": "reserve"}}}).encode("utf-8")
    status_msg = json.dumps({"msg": {"cmd": "devStatus", "data": {}}}).encode("utf-8")
    try:
        sock.sendto(scan_msg, (MCAST_GROUP, SCAN_PORT))
        with lock:
            ips = list(devices.keys())
        for ip in ips:
            sock.sendto(status_msg, (ip, CMD_PORT))
    except Exception:
        pass
    finally:
        sock.close()

def poller_loop():
    while True:
        trigger_scan_and_polls()
        time.sleep(5)

def render_web_ui():
    with lock:
        devs = list(devices.values())
        cats = dict(scene_catalog)
    items_html = []
    for _, info in cats.items():
        sku = info.get("sku", "Light")
        for s in sorted(info.get("scenes", {}).values(), key=lambda x: (x["instance"], x["name"].lower())):
            tag = "DIY" if s["instance"] == "diyScene" else "Scene"
            safe_name = s["name"].replace("&", "&amp;").replace("<", "&lt;").replace('"', "&quot;")
            js_name = s["name"].replace("\\", "\\\\").replace("'", "\\'")
            items_html.append(
                f'<div class="item" data-name="{safe_name.lower()}">'
                f'<span><b>{safe_name}</b> <small>({sku} &bull; {tag})</small></span>'
                f'<button type="button" onclick="copyName(this, \'{js_name}\')">Copy</button></div>'
            )
    list_block = "".join(items_html) or "<p>No Govee API key saved yet (local LAN mode active).</p>"
    return f"""<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Govee LAN Relay &amp; Scene Browser</title>
<style>body{{font-family:system-ui,sans-serif;max-width:680px;margin:24px auto;padding:0 16px;background:#111;color:#eee}}
input{{width:100%;padding:10px;font-size:16px;border-radius:8px;border:1px solid #444;background:#222;color:#fff;box-sizing:border-box}}
.item{{display:flex;justify-content:space-between;align-items:center;padding:10px 12px;border-bottom:1px solid #2a2a2a}}
button{{background:#2563eb;color:#fff;border:none;border-radius:6px;padding:6px 12px;cursor:pointer}}
small{{color:#9ca3af}}</style></head><body>
<h2>Govee LAN Relay &amp; Scene Browser</h2>
<p>Discovered LAN Lights: <b>{len(devs)}</b> &bull; <a href="/?refresh=1" style="color:#60a5fa">Refresh Scene List</a></p>
<form method="POST" action="/save-key" style="margin:12px 0;display:flex;gap:8px">
<input name="api_key" placeholder="Paste Govee API Key (optional, saved locally on Pi)..." style="flex:1">
<button type="submit">Save Key</button></form>
<p><small>Copy any exact Scene or DIY name below and paste it into SmartThings &rarr; Settings &rarr; Custom Scene / DIY 1&ndash;5.</small></p>
<input id="q" placeholder="Search scenes &amp; DIYs (e.g. bed time, Sunset, Rainbow)..." oninput="filterList()">
<div id="list" style="margin-top:12px">{list_block}</div>
<script>
function filterList(){{var v=document.getElementById('q').value.toLowerCase();
document.querySelectorAll('.item').forEach(function(el){{el.style.display=el.dataset.name.includes(v)?'flex':'none';}});}}
function copyName(btn,txt){{navigator.clipboard.writeText(txt);btn.textContent='Copied!';setTimeout(()=>btn.textContent='Copy',1200);}}
</script></body></html>"""

ThreadingHTTPServer.allow_reuse_address = True

class RelayHandler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        return

    def _send_json(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/" or self.path.startswith("/?"):
            if "refresh=1" in self.path:
                refresh_scene_catalog()
            html = render_web_ui().encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(html)))
            self.end_headers()
            self.wfile.write(html)
            return
        if self.path.startswith("/api/scan"):
            trigger_scan_and_polls()
            time.sleep(1.0)
        elif self.path.startswith("/api/devices"):
            trigger_scan_and_polls()
            time.sleep(0.35)
        elif self.path.startswith("/api/scenes"):
            with lock:
                all_scenes = {mac: sorted([v["name"] for v in info["scenes"].values()]) for mac, info in scene_catalog.items()}
            self._send_json(200, {"scenes": all_scenes})
            return
        if self.path.startswith("/api/"):
            with lock:
                now = time.time()
                device_snapshot = []
                for entry in devices.values():
                    item = dict(entry)
                    item["online"] = (now - float(entry.get("last_seen", 0))) <= DEVICE_STALE_AFTER
                    device_snapshot.append(item)
                body_obj = {"devices": device_snapshot, "api_configured": bool(scene_catalog)}
            self._send_json(200, body_obj)
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        if self.path == "/save-key":
            length = int(self.headers.get("Content-Length", 0))
            raw = self.rfile.read(length).decode("utf-8", errors="ignore")
            new_key = (parse_qs(raw).get("api_key", [""])[0]).strip()
            if new_key:
                with open(SECRETS_PATH, "w", encoding="utf-8") as f:
                    json.dump({"api_key": new_key}, f, indent=2)
                try:
                    os.chmod(SECRETS_PATH, 0o600)
                except Exception:
                    pass
                refresh_scene_catalog()
            self.send_response(303)
            self.send_header("Location", "/")
            self.end_headers()
            return
        if self.path.startswith("/api/scene"):
            length = int(self.headers.get("Content-Length", 0))
            raw = self.rfile.read(length).decode("utf-8", errors="ignore")
            try:
                data = json.loads(raw)
            except Exception:
                self._send_json(400, {"ok": False, "error": "Invalid JSON"})
                return
            ok, msg = trigger_cloud_scene(data.get("ip", ""), data.get("scene", ""))
            self._send_json(200 if ok else 400, {"ok": ok, "scene": msg})
        else:
            self.send_response(404)
            self.end_headers()

if __name__ == "__main__":
    threading.Thread(target=discovery_beacon, daemon=True).start()
    threading.Thread(target=udp_listener, daemon=True).start()
    threading.Thread(target=poller_loop, daemon=True).start()
    threading.Thread(target=refresh_scene_catalog, daemon=True).start()
    trigger_scan_and_polls()
    server = ThreadingHTTPServer(("0.0.0.0", HTTP_PORT), RelayHandler)
    server.serve_forever()
