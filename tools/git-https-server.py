#!/usr/bin/env python3
"""HTTPS git server on localhost for the account checks in tools/snap.sh.

Serves the bare repositories under a folder to Basic auth with password "good-token" (any user name), like the
hosts do with access tokens. Prints its port, and logs "METHOD PATH USER" of each accepted request to requests.log.
Usage: git-https-server.py <folder>
"""
import base64
import http.server
import os
import ssl
import subprocess
import sys
import threading

root = os.path.abspath(sys.argv[1])
cert, key = os.path.join(root, "cert.pem"), os.path.join(root, "key.pem")
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=localhost",
                "-keyout", key, "-out", cert], check=True, capture_output=True)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        if self.headers.get("Transfer-Encoding") != "chunked":
            return self.rfile.read(int(self.headers.get("Content-Length") or 0))
        data = b""
        while size := int(self.rfile.readline(), 16):
            data += self.rfile.read(size)
            self.rfile.readline()
        self.rfile.readline()
        return data

    def handle_git(self):
        body = self.body()
        auth = self.headers.get("Authorization", "")
        user, _, password = base64.b64decode(auth[6:]).decode().partition(":") if auth.startswith("Basic ") else ("", "", "")
        if password != "good-token":
            return self.reply(401, headers=[("WWW-Authenticate", 'Basic realm="test"')])
        path, _, query = self.path.partition("?")
        with open(os.path.join(root, "requests.log"), "a") as log:
            log.write(f"{self.command} {path} {user}\n")
        if path.endswith("/locks"):
            return self.reply(200, b'{"locks":[]}', [("Content-Type", "application/vnd.git-lfs+json")])
        env = os.environ | {
            "GIT_PROJECT_ROOT": root, "GIT_HTTP_EXPORT_ALL": "1", "PATH_INFO": path, "QUERY_STRING": query, "REMOTE_USER": user,
            "REQUEST_METHOD": self.command, "CONTENT_TYPE": self.headers.get("Content-Type", ""), "CONTENT_LENGTH": str(len(body)),
            "HTTP_CONTENT_ENCODING": self.headers.get("Content-Encoding", ""), "GIT_PROTOCOL": self.headers.get("Git-Protocol", ""),
        }
        out = subprocess.run(["git", "http-backend"], input=body, env=env, capture_output=True).stdout
        head, _, content = out.partition(b"\r\n\r\n")
        headers = [tuple(line.split(": ", 1)) for line in head.decode().split("\r\n") if ": " in line]
        status = next((int(value.split()[0]) for name, value in headers if name == "Status"), 200)
        self.reply(status, content, [pair for pair in headers if pair[0] != "Status"])

    do_GET = do_POST = handle_git

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(cert, key)
server.socket = context.wrap_socket(server.socket, server_side=True)
print(server.server_port, flush=True)
# Ends with the process that started it, also after a crash.
threading.Thread(target=lambda: (sys.stdin.read(), os._exit(0)), daemon=True).start()
server.serve_forever()
