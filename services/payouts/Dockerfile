# The tool server and the approval page. APP decides which one starts.
#checkov:skip=CKV_DOCKER_2:Cloud Run and Agent Runtime do their own health checks and ignore this one
FROM python:3.12-slim@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes -r requirements.txt
COPY payouts/ payouts/

RUN useradd --system --uid 10001 app
USER 10001
EXPOSE 8080
CMD ["python", "-m", "payouts.main"]
