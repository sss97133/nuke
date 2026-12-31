"""Private, disposable PostgREST integration tests. No production settings or accounts."""
import contextlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import socket
import stat
import subprocess
import tempfile
import threading
import time
import uuid

HERE = Path(__file__).resolve().parent
_LIBPQ = os.environ.get("TEST_LIBPQ", "/opt/homebrew/opt/postgresql@17/lib/postgresql")
_JOSE = Path(os.environ.get("TEST_JOSE",HERE.parents[2]/"node_modules/jose"))
_SIGN = """
const { SignJWT } = require(process.argv[1]);
const {sub, key, role} = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
new SignJWT({role, sub}).setProtectedHeader({alg:"HS256"})
   .setIssuedAt().setExpirationTime("10m").sign(new TextEncoder().encode(key))
   .then(jwt=>process.stdout.write(jwt));
"""

class Client:
    def __init__(self, port, key):
        self.port = port
        self._key = key
        self._tokens = {}
        self._lock = threading.Lock()

    def _sign(self, user):
        service = user=="service_role"
        sub = "00000000-0000-4000-8000-000000000000" if service else str(uuid.UUID(str(user)))
        if not service and uuid.UUID(sub).int == 0: raise ValueError("Null test user")
        role = "service_role" if service else "authenticated"
        with self._lock:
            deadline, token = self._tokens.get(sub, (0, None))
            if deadline <= time.monotonic():
                token = subprocess.run(["node", "-e", _SIGN, str(_JOSE)],
                    input=json.dumps({"key": self._key, "sub": sub, "role": role}), capture_output=True,
                    env={"PATH": os.environ["PATH"], "TMPDIR":os.environ.get("TMPDIR","/tmp"),
                         "NODE_DISABLE_COMPILE_CACHE":"1"}, text=True, timeout=6, check=True
                ).stdout
                self._tokens[sub] = (time.monotonic() + 540, token)
            return token

    def request(self, method, path, *, user=None, data=None, headers=None):
        """Return (HTTP status, JSON body or decoded text or None) including on errors."""
        if not path.startswith("/") or path.startswith("//"):
            raise ValueError("Expected a relative PostgREST path beginning with /")
        method = method.upper()
        headers = dict(headers or {})
        if any(h.lower() in ("host", "authorization") for h in headers):
            raise ValueError("Host and credentials are owned by the local harness")
        if user is not None:
            headers["Authorization"] = "Bearer " + self._sign(user)
        body = None
        if data is not None:
            headers.setdefault("Content-Type","application/json")
            body = json.dumps(data, allow_nan=False, default=str).encode()
        with contextlib.closing(http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)) as conn:
            conn.request(method, path, body, headers)
            reply = conn.getresponse()
            raw = reply.read()
            if raw:
                try:
                    return reply.status, json.loads(raw)
                except json.JSONDecodeError:
                    return reply.status, raw.decode("utf8", errors="replace")
            return reply.status, None

@contextlib.contextmanager
def serve(host=None, port=None, database=None):
    """Start only on loopback. Supply PGHOST/PORT/DATABASE from a temporary PG17 cluster."""
    host = Path(host or os.environ["PGHOST"])
    port = int(port or os.environ["PGPORT"])
    database = database or os.environ["PGDATABASE"]
    if not host.is_absolute() or not stat.S_ISSOCK((host / f".s.PGSQL.{port}").stat().st_mode):
        raise ValueError("PGHOST must be the local temporary PostgreSQL socket directory")
    if not re.fullmatch(r"[a-zA-Z0-9_-]+",database) or not 1<=port<=65535:
        raise ValueError("Expected the name and port of the disposable test cluster")
    if not _JOSE.joinpath("package.json").is_file():
        raise FileNotFoundError(f"Local JOSE dependency missing: {_JOSE}")
    with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as listener:
        listener.bind(("127.0.0.1",0))
        http_port = listener.getsockname()[1]
    key = secrets.token_urlsafe(48)
    dbhost = str(host).replace("\\", "\\\\").replace("'", "\\'")
    env = {
        "PATH": os.environ["PATH"], "TMPDIR":os.environ.get("TMPDIR","/tmp"), "LANG": "en_US.UTF-8",
        "DYLD_LIBRARY_PATH": _LIBPQ, "PGPASSFILE": "/dev/null",
        "PGRST_DB_URI":f"host='{dbhost}' port={port} dbname={database} user=authenticator connect_timeout=3",
        "PGRST_DB_SCHEMAS":"commerce", "PGRST_DB_ANON_ROLE":"anon",
        "PGRST_DB_CONFIG":"false", "PGRST_DB_CHANNEL_ENABLED":"false",
        "PGRST_DB_EXTRA_SEARCH_PATH":"pg_catalog",
        "PGRST_DB_POOL":"5","PGRST_DB_POOL_ACQUISITION_TIMEOUT":"4",
        "PGRST_JWT_SECRET":key, "PGRST_SERVER_HOST":"127.0.0.1",
        "PGRST_SERVER_PORT":str(http_port), "PGRST_LOG_LEVEL":"error",
    }
    api = Client(http_port, key)
    with tempfile.TemporaryFile(dir=host) as logs:
        proc = subprocess.Popen([os.environ["TEST_POSTGREST"]], env=env, cwd=HERE,
                                stdin=subprocess.DEVNULL, stdout=logs, stderr=logs)
        try:
            deadline = time.monotonic()+12
            ready = False
            last = None
            while proc.poll() is None and time.monotonic()<deadline:
                try:
                    status, payload = api.request("GET","/")
                    if status == 200 and isinstance(payload,dict) and "paths" in payload:
                        ready=True
                        break
                    last = status
                except (OSError, http.client.HTTPException):
                    pass
                time.sleep(.1)
            if not ready:
                logs.seek(0)
                detail=logs.read()[-850:].decode(errors="replace").replace(key, "[omitted]")
                raise RuntimeError(f"Local PostgREST startup failed (status {last}): {detail}")
            yield api
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
