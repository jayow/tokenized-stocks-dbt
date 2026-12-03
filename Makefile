# Where Tokenized Stocks Trade pipeline. Each run: extract + load (Python), then transform + test (dbt).
PY  = .venv/bin/python
DBT = cd warehouse && ../.venv/bin/dbt
DBT_ARGS = --profiles-dir .

.PHONY: setup build daily backfill serve docs

setup:            ## create the venv and install Python deps
	uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r requirements.txt

build:            ## run all dbt models and tests
	$(DBT) build $(DBT_ARGS)

daily:            ## everyday run: extract, load, dbt build + tests, export
	$(PY) pipeline/run.py daily

backfill:         ## one-time: same as daily, but pages pool history back to each pool's creation
	$(PY) pipeline/run.py backfill

serve:            ## local site at http://localhost:8080 (no scheduler)
	$(PY) server.py --no-scheduler

docs:             ## dbt docs site with the lineage graph
	$(DBT) docs generate $(DBT_ARGS) && $(DBT) docs serve $(DBT_ARGS)
