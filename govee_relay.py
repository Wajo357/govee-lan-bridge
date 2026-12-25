#!/usr/bin/env python3
import json
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MCAST_GROUP = "239.255.255.250"
SCAN_PORT = 4001
LISTEN_PORT = 4002
CMD_PORT = 4003
HTTP_PORT = 5056

devices = {}
lock = threading.Lock()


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

    def do_GET(self):
        if self.path.startswith("/api/scan"):
            trigger_scan_and_polls()
            time.sleep(1.0)
        elif self.path.startswith("/api/devices"):
            trigger_scan_and_polls()
            time.sleep(0.35)
        if self.path.startswith("/api/"):
            with lock:
                body = json.dumps({"devices": list(devices.values())}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()


if __name__ == "__main__":
    threading.Thread(target=discovery_beacon, daemon=True).start()
    threading.Thread(target=udp_listener, daemon=True).start()
    threading.Thread(target=poller_loop, daemon=True).start()
    trigger_scan_and_polls()
    server = ThreadingHTTPServer(("0.0.0.0", HTTP_PORT), RelayHandler)
    server.serve_forever()
