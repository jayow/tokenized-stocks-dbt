FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
# Warehouse and exported JSON live on the Railway volume mounted at /data.
ENV WAREHOUSE_PATH=/data/warehouse.duckdb \
    SITE_DIR=/data/site \
    PYTHONUNBUFFERED=1
CMD ["python", "server.py"]
