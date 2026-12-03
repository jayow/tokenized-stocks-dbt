"""CoinGecko Pro API client. Key comes from the environment (Railway) or .env (local); never printed."""
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

BASE = "https://pro-api.coingecko.com/api/v3"
ROOT = Path(__file__).resolve().parent.parent
calls = 0


def _key():
    if os.environ.get("COINGECKO_API_KEY"):
        return os.environ["COINGECKO_API_KEY"]
    env = ROOT / ".env"
    if env.exists():
        for line in env.read_text().splitlines():
            if line.startswith("COINGECKO_API_KEY="):
                return line.split("=", 1)[1].strip()
    raise SystemExit("COINGECKO_API_KEY missing (set it in .env or the environment)")


KEY = _key()


class NotFound(Exception):
    pass


def get(path, **params):
    """GET a CoinGecko endpoint. Retries on 429 and 5xx; raises NotFound on 404."""
    global calls
    url = BASE + urllib.parse.quote(path, safe="/:") + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"x-cg-pro-api-key": KEY, "accept": "application/json"})
    for attempt in range(5):
        calls += 1
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 404:
                raise NotFound(path)
            if (e.code == 429 or e.code >= 500) and attempt < 4:
                time.sleep(2 ** attempt)
                continue
            raise RuntimeError(f"HTTP {e.code} on {path}: {e.read()[:300]!r}")
        except urllib.error.URLError:
            if attempt < 4:
                time.sleep(2 ** attempt)
                continue
            raise
