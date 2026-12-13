"""Serve the conversation page without starting it from the gateway."""

from __future__ import annotations

import http.server
import os
import re
import socket
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

PAGE = Path(__file__).with_name("page.html")
DEFAULT_PORT = 8094
DEFAULT_GATEWAY = "https://messengers.holix-agent.ru"
_MEDIA = re.compile(r"^/media/([A-Za-z0-9_-]{8,128})$")


def profile_name(raw: str | None) -> str:
    """One profile folder name. Anything else is refused."""
    text = (raw or "default").strip() or "default"
    if ".." in text or "/" in text or "\\" in text or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", text):
        raise ValueError(f"unknown profile name: {text}")
    return text


def with_profile(path: str, profile: str) -> str:
    """Add the page profile to a gateway URL that does not already name one."""
    name = profile_name(profile)
    if re.search(r"(?:^|[?&])profile=", path):
        return path
    joiner = "&" if "?" in path else "?"
    return f"{path}{joiner}profile={urllib.parse.quote(name)}"


def register_url() -> str:
    """Where the private registration page lives. Same host uses /register."""
    raw = os.environ.get("HOLIX_REGISTER_URL", "/register").strip() or "/register"
    if raw.startswith("/") or raw.startswith("http://") or raw.startswith("https://"):
        return raw
    return "/register"


def render_page(gateway: str, profile: str = "default") -> bytes:
    """Fill the page with the gateway and the profile the browser should call."""
    base = gateway.strip().rstrip("/") or DEFAULT_GATEWAY
    html = PAGE.read_text(encoding="utf-8")
    html = html.replace("__HOLIX_GATEWAY__", base)
    html = html.replace("__HOLIX_PROFILE__", profile_name(profile))
    html = html.replace("__HOLIX_REGISTER__", register_url())
    return html.encode("utf-8")


class VoiceUIServer(http.server.ThreadingHTTPServer):
    """One page for one profile. The dialogue itself stays on the gateway WebSocket."""

    def __init__(self, host: str, port: int, gateway: str, profile: str = "default") -> None:
        self.gateway = gateway.strip().rstrip("/") or DEFAULT_GATEWAY
        self.profile = profile_name(profile)
        super().__init__((host, port), _Handler)


class _Handler(http.server.BaseHTTPRequestHandler):
    server: VoiceUIServer

    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path == "/settings":
            self._proxy_settings()
            return
        if path == "/print":
            self._proxy_path(with_profile("/v1/voice/print", self.server.profile), limit=0, timeout=5)
            return
        if _MEDIA.match(path):
            self._proxy_media()
            return
        if path not in ("/", "/index.html"):
            self.send_error(404)
            return
        body = render_page(self.server.gateway, self.server.profile)
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_PUT(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path != "/settings":
            self.send_error(404)
            return
        self._proxy_settings()

    def do_POST(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path != "/print":
            self.send_error(404)
            return
        self._proxy_path(with_profile("/v1/voice/print", self.server.profile), limit=2_000_000, timeout=30)

    def _proxy_settings(self) -> None:
        """Forward dialogue settings to the gateway. The browser stays same-origin."""
        query = ""
        if "?" in self.path:
            query = "?" + self.path.split("?", 1)[1]
        self._proxy_path(with_profile("/v1/voice/settings" + query, self.server.profile), limit=65536, timeout=5)

    def _proxy_path(self, upstream: str, *, limit: int, timeout: float) -> None:
        """Forward one small JSON or WAV request. The browser stays same-origin."""
        length = int(self.headers.get("Content-Length") or "0")
        if length < 0 or length > limit:
            self.send_error(413)
            return
        payload = self.rfile.read(length) if length else None
        headers: dict[str, str] = {}
        for name in ("X-API-Key", "Authorization", "Content-Type"):
            value = self.headers.get(name)
            if value:
                headers[name] = value
        request = urllib.request.Request(
            self.server.gateway + upstream,
            data=payload,
            headers=headers,
            method=self.command,
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                body = response.read()
                status = response.status
                content_type = response.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as exc:
            body = exc.read()
            status = exc.code
            content_type = exc.headers.get("Content-Type", "application/json")
        except (OSError, urllib.error.URLError, TimeoutError, ValueError):
            body = b'{"detail":"gateway unavailable"}'
            status = 502
            content_type = "application/json"
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _proxy_media(self) -> None:
        """Forward one generated file. The browser stays on this origin."""
        match = _MEDIA.match(self.path.split("?", 1)[0])
        if match is None:
            self.send_error(404)
            return
        url = self.server.gateway + "/v1/voice/media/" + match.group(1)
        headers: dict[str, str] = {}
        for name in ("X-API-Key", "Authorization"):
            value = self.headers.get(name)
            if value:
                headers[name] = value
        request = urllib.request.Request(url, headers=headers, method="GET")
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                self._write_upstream(response.status, response.headers.get("Content-Type"), response)
        except urllib.error.HTTPError as exc:
            self._write_upstream(exc.code, exc.headers.get("Content-Type"), exc)
        except (OSError, urllib.error.URLError, TimeoutError, ValueError):
            body = b'{"detail":"gateway unavailable"}'
            self.send_response(502)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    def _write_upstream(self, status: int, content_type: str | None, upstream: object) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type or "application/octet-stream")
        length = getattr(getattr(upstream, "headers", None), "get", lambda _name: None)("Content-Length")
        if length:
            self.send_header("Content-Length", length)
        self.send_header("Cache-Control", "private")
        self.end_headers()
        while True:
            chunk = upstream.read(65536)  # type: ignore[attr-defined]
            if not chunk:
                break
            self.wfile.write(chunk)

    def log_message(self, fmt: str, *args: object) -> None:
        return


def port_is_free(host: str, port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.settimeout(0.2)
        return sock.connect_ex((host, port)) != 0


def lan_address() -> str | None:
    """Wi-Fi address other devices on this network use. Skip VPN tunnels."""
    import subprocess

    for iface in ("en0", "en1"):
        try:
            out = subprocess.check_output(
                ["ipconfig", "getifaddr", iface], text=True, timeout=1
            ).strip()
        except (OSError, subprocess.SubprocessError):
            continue
        if out and not out.startswith("127."):
            return out
    return None


def serve(host: str, port: int, gateway: str, profile: str = "default") -> None:
    """Block and serve the page for one profile. Ctrl+C stops only this process."""
    httpd = VoiceUIServer(host, port, gateway, profile)
    shown = "127.0.0.1" if host in ("0.0.0.0", "::") else host
    print(f"Holix voice UI: http://{shown}:{port}")
    if host in ("0.0.0.0", "::"):
        extra = lan_address()
        if extra and extra != shown:
            print(f"On the local network: http://{extra}:{port}")
    print(f"Gateway: {httpd.gateway}")
    print(f"Profile: {httpd.profile}")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped")
    finally:
        httpd.server_close()


def main() -> None:
    import argparse

    parser = argparse.ArgumentParser(description="Serve the Holix dialogue page")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--gateway", default=DEFAULT_GATEWAY)
    parser.add_argument("--profile", default="default")
    args = parser.parse_args()
    serve(args.host, args.port, args.gateway, args.profile)


if __name__ == "__main__":
    main()
