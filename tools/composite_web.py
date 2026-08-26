#!/usr/bin/env python3
"""Local Web UI for the Chromatic composite encoder runtime controls."""

import argparse
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from composite_control import encode_value, find_device, send_frame


HTML_PATH = Path(__file__).with_name("composite_web.html")
CURRENT_TUNING = {
    "frequency": 3579863,
    "black": 40,
    "luma": 128,
    "saturation": 128,
    "hue": 330.0,
    "burst": 128,
    "pattern": "game",
}
FPGA_DEFAULTS = {
    "frequency": 3579733,
    "black": 60,
    "luma": 128,
    "saturation": 32,
    "hue": 300.0,
    "burst": 128,
    "pattern": "bars",
}


class ControlServer(ThreadingHTTPServer):
    def __init__(self, address, handler, device):
        super().__init__(address, handler)
        self.device = device
        self.state = dict(CURRENT_TUNING)
        self.serial_lock = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def send_json(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            body = HTML_PATH.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path == "/api/state":
            self.send_json(200, {"device": self.server.device, **self.server.state})
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path != "/api/control":
            self.send_error(404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            request = json.loads(self.rfile.read(length))
            command = request["command"]
            raw_value = request.get("value")
            if command not in (*CURRENT_TUNING, "reset"):
                raise ValueError("unknown command")
            value = encode_value(command, None if command == "reset" else str(raw_value))
            with self.server.serial_lock:
                send_frame(self.server.device, command, value)
            if command == "reset":
                self.server.state = dict(FPGA_DEFAULTS)
            else:
                self.server.state[command] = raw_value
            self.send_json(200, {"ok": True, "device": self.server.device, **self.server.state})
        except (KeyError, ValueError, OSError) as error:
            self.send_json(400, {"ok": False, "error": str(error)})

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} - {fmt % args}")


def main():
    parser = argparse.ArgumentParser(description="Chromatic composite control Web UI")
    parser.add_argument("--device", help="USB UART device")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    device = find_device(args.device)
    server = ControlServer((args.host, args.port), Handler, device)
    print(f"Chromatic composite UI: http://{args.host}:{args.port}")
    print(f"USB UART: {device}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
