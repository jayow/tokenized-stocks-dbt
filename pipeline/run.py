"""Runs the whole pipeline: extract + load (Python), transform + test (dbt), export (JSON for the site).

Usage: python pipeline/run.py daily|backfill
Writes a run record to $SITE_DIR/status.json so the site can show when data last updated.
"""
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PY = sys.executable
DBT = str(Path(PY).parent / "dbt")
SITE_DIR = Path(os.environ.get("SITE_DIR") or ROOT / "data" / "site")


def steps(mode):
    backfill = ["--backfill"] if mode == "backfill" else []
    dbt = [DBT, "--no-use-colors"]
    d = ["--profiles-dir", "."]
    out = [
        # First, so the 24h windows close at about 00:20 UTC. Uses the universe from the last run.
        ("extract snapshot", [PY, "pipeline/extract.py", "snapshot"], ROOT),
        ("extract refs", [PY, "pipeline/extract.py", "refs"], ROOT),
        ("extract rwas", [PY, "pipeline/extract.py", "rwas"], ROOT),
        ("dbt universe", dbt + ["build", *d, "--select", "+int_universe"], ROOT / "warehouse"),
    ]
    # Pool lists (for real-pool reserves) and weekly holder counts run in every mode.
    out += [("extract pools", [PY, "pipeline/extract.py", "pools"], ROOT)]
    # Hourly candles of today's real pools, for volume by US market session.
    out += [
        ("dbt pool tokens", dbt + ["build", *d, "--select", "+int_pool_tokens", "stg_onchain__pool_ohlcv_hour"],
         ROOT / "warehouse"),
        ("extract ohlcv_hour", [PY, "pipeline/extract.py", "ohlcv_hour"], ROOT),
    ]
    # LIGHT=1 skips the pool candle history (the bulk of the API calls) and keeps the daily 24h snapshot.
    # Use it once the free Analyst key ends and a smaller plan is in place.
    if os.environ.get("LIGHT") != "1":
        out += [
            ("dbt tracked pools", dbt + ["build", *d, "--select", "+int_tracked_pools"], ROOT / "warehouse"),
            ("extract ohlcv", [PY, "pipeline/extract.py", "ohlcv", *backfill], ROOT),
            ("extract market_chart", [PY, "pipeline/extract.py", "market_chart"], ROOT),
        ]
    out += [
        ("extract holders", [PY, "pipeline/extract.py", "holders"], ROOT),
        ("extract top_holders", [PY, "pipeline/extract.py", "top_holders"], ROOT),
        ("extract trades", [PY, "pipeline/extract.py", "trades"], ROOT),
    ]
    out += [
        ("dbt source freshness", dbt + ["source", "freshness", *d], ROOT / "warehouse"),
        ("dbt build", dbt + ["build", *d], ROOT / "warehouse"),
        # One self-contained HTML page with the model lineage, served at /docs.
        ("dbt docs", dbt + ["docs", "generate", "--static", *d], ROOT / "warehouse"),
        ("export", [PY, "pipeline/export.py"], ROOT),
    ]
    return out


def main(mode):
    SITE_DIR.mkdir(parents=True, exist_ok=True)
    record = {"mode": mode, "started_at": datetime.now(timezone.utc).isoformat(), "steps": [], "ok": True}
    for name, cmd, cwd in steps(mode):
        t = time.time()
        print(f"== {name}", flush=True)
        r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
        sys.stdout.write(r.stdout[-4000:])
        sys.stderr.write(r.stderr[-4000:])
        record["steps"].append({"step": name, "ok": r.returncode == 0, "seconds": round(time.time() - t)})
        if r.returncode != 0:
            record["ok"] = False
            record["error"] = (r.stdout + r.stderr)[-2000:]
            break  # later steps depend on this one; the site keeps serving the last good export
    record["finished_at"] = datetime.now(timezone.utc).isoformat()
    (SITE_DIR / "status.json").write_text(json.dumps(record, indent=2))
    return record["ok"]


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "daily"
    assert mode in ("daily", "backfill"), mode
    sys.exit(0 if main(mode) else 1)
