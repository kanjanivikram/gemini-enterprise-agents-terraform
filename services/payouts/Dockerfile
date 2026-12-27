# The tool server and the approval page. APP decides which one starts.
#checkov:skip=CKV_DOCKER_2:Cloud Run and Agent Runtime do their own health checks and ignore this one
FROM python:3.15-slim@sha256:0f67aa500f18586fe4e9bb124c4431661e28e5254fddab76027fc8b8fc751b8a

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes -r requirements.txt
COPY payouts/ payouts/

RUN useradd --system --uid 10001 app
USER 10001
EXPOSE 8080
CMD ["python", "-m", "payouts.main"]
