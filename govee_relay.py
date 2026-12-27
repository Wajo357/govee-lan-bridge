#!/usr/bin/env python3
import json
import os
import socket
import threading
import time
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MCAST_GROUP = "239.255.255.250"
SCAN_PORT = 4001
LISTEN_PORT = 4002
CMD_PORT = 4003
HTTP_PORT = 5056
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
        print(f"Loaded Govee API scenes for {len(new_catalog)} device(s)", flush=True)
    except Exception as e:
        print(f"Govee API scene catalog refresh failed: {e}", flush=True)


def trigger_cloud_scene(ip, scene_query):
    query = str(scene_query or "").strip()
    if not query:
        return False, "Empty scene name"
    with lock:
        dev_entry = devices.get(ip, {})
        mac = str(dev_entry.get("device", "")).upper()
        cat = scene_catalog.get(mac)
        if not cat and len(scene_catalog) == 1:
            cat = next(iter(scene_catalog.values()))
    if not cat:
        return False, "No Govee API catalog loaded for device"
    match = cat["scenes"].get(query.lower())
    if not match:
        for k, v in cat["scenes"].items():
            if query.lower() in k:
                match = v
                break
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
        if self.path.startswith("/api/scan"):
            trigger_scan_and_polls()
            time.sleep(1.0)
        elif self.path.startswith("/api/devices"):
            trigger_scan_and_polls()
            time.sleep(0.35)
        elif self.path.startswith("/api/scenes"):
            with lock:
                all_scenes = {
                    mac: sorted([v["name"] for v in info["scenes"].values()])
                    for mac, info in scene_catalog.items()
                }
            self._send_json(200, {"scenes": all_scenes})
            return
        if self.path.startswith("/api/"):
            with lock:
                body_obj = {"devices": list(devices.values())}
            self._send_json(200, body_obj)
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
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
