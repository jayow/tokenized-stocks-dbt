"""Tiny CoinGecko Pro client. Reads COINGECKO_API_KEY from .env; never prints it."""
import json, os, time, urllib.request, urllib.parse
from pathlib import Path

BASE = "https://pro-api.coingecko.com/api/v3"

def _key():
    for line in (Path(__file__).parent / ".env").read_text().splitlines():
        if line.startswith("COINGECKO_API_KEY="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("COINGECKO_API_KEY missing in .env")

KEY = _key()

def get(path, **params):
    url = BASE + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"x-cg-pro-api-key": KEY, "accept": "application/json"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 429 and attempt < 2:
                time.sleep(2); continue
            raise SystemExit(f"HTTP {e.code} on {path}: {e.read()[:300]!r}")
