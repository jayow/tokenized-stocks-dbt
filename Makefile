# Liquidity Migration Map pipeline. Each run: extract + load (Python), then transform + test (dbt).
PY  = .venv/bin/python
DBT = cd warehouse && ../.venv/bin/dbt
DBT_ARGS = --profiles-dir .

.PHONY: setup refs pools ohlcv market_chart build daily backfill docs

setup:            ## create the venv and install Python deps
	uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r requirements.txt

build:            ## run all dbt models and tests
	$(DBT) build $(DBT_ARGS)

daily:            ## everyday run: refresh refs, pools, latest candles, total volume
	$(PY) pipeline/extract.py refs
	$(DBT) build $(DBT_ARGS) --select +int_universe
	$(PY) pipeline/extract.py pools
	$(DBT) build $(DBT_ARGS) --select +int_tracked_pools
	$(PY) pipeline/extract.py ohlcv
	$(PY) pipeline/extract.py market_chart
	$(DBT) source freshness $(DBT_ARGS)
	$(DBT) build $(DBT_ARGS)

backfill:         ## one-time: same as daily but pages pool history back to each pool's creation
	$(PY) pipeline/extract.py refs
	$(DBT) build $(DBT_ARGS) --select +int_universe
	$(PY) pipeline/extract.py pools
	$(DBT) build $(DBT_ARGS) --select +int_tracked_pools
	$(PY) pipeline/extract.py ohlcv --backfill
	$(PY) pipeline/extract.py market_chart
	$(DBT) build $(DBT_ARGS)

docs:             ## dbt docs site with the lineage graph
	$(DBT) docs generate $(DBT_ARGS) && $(DBT) docs serve $(DBT_ARGS)
