"""One Railway service: serves the site and runs the pipeline once a day.

  /                 dashboard (web/)
  /data/...         exported JSON (written by pipeline/export.py to $SITE_DIR/data)
  /status.json      last pipeline run
  /docs/            dbt docs (model lineage), written by the pipeline

The daily run starts at RUN_AT_UTC (default 00:20, after CoinGecko's daily candles close at 00:00 UTC).
Standard library only, so the image stays small.
"""
import functools
import os
import subprocess
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SITE_DIR = Path(os.environ.get("SITE_DIR") or ROOT / "data" / "site")
RUN_AT = os.environ.get("RUN_AT_UTC", "00:20")
PORT = int(os.environ.get("PORT", "8080"))


def run_pipeline(mode="daily"):
    print(f"[scheduler] starting {mode} run", flush=True)
    r = subprocess.run([sys.executable, "pipeline/run.py", mode], cwd=ROOT)
    print(f"[scheduler] {mode} run finished, exit {r.returncode}", flush=True)


def scheduler():
    hh, mm = (int(x) for x in RUN_AT.split(":"))
    if not (SITE_DIR / "data" / "meta.json").exists():
        # Fresh volume with an uploaded warehouse but no export yet.
        subprocess.run([sys.executable, "pipeline/export.py"], cwd=ROOT)
    while True:
        now = datetime.now(timezone.utc)
        nxt = now.replace(hour=hh, minute=mm, second=0, microsecond=0)
        if nxt <= now:
            nxt += timedelta(days=1)
        print(f"[scheduler] next run at {nxt.isoformat()}", flush=True)
        time.sleep((nxt - now).total_seconds())
        run_pipeline()


class Handler(SimpleHTTPRequestHandler):
    def translate_path(self, path):
        clean = path.split("?", 1)[0]
        if clean.startswith("/data/") or clean == "/status.json":
            base, rel = SITE_DIR, clean.lstrip("/")
        elif clean.rstrip("/") == "/docs":
            base, rel = SITE_DIR, "docs/index.html"
        else:
            base, rel = ROOT / "web", clean.lstrip("/") or "index.html"
        target = (base / rel).resolve()
        return str(target) if str(target).startswith(str(base.resolve())) else str(base / "__missing__")

    def end_headers(self):
        # meta.json and status.json always revalidate; other data files are requested with ?v=<export time>,
        # so they can be cached and a new export still shows at once. Pages revalidate so a deploy shows at once.
        if self.path.startswith("/data/") and "?v=" in self.path:
            self.send_header("Cache-Control", "public, max-age=86400")
        else:
            self.send_header("Cache-Control", "no-cache")
        super().end_headers()


if __name__ == "__main__":
    if "--no-scheduler" not in sys.argv:
        threading.Thread(target=scheduler, daemon=True).start()
    print(f"serving on :{PORT}, site data in {SITE_DIR}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
