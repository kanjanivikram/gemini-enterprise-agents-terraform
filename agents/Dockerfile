# One image recipe for all four agents. AGENT picks the one to include, so an
# agent's image doesn't contain the code of the others.
#checkov:skip=CKV_DOCKER_2:Cloud Run and Agent Runtime do their own health checks and ignore this one
FROM python:3.15-slim@sha256:0f67aa500f18586fe4e9bb124c4431661e28e5254fddab76027fc8b8fc751b8a

# Agent Gateway inspects what agents send, so it opens TLS connections with its
# own certificate. The build passes that certificate in, and only this
# container trusts it.
ARG AGENT_GATEWAY_ROOT_CERTIFICATES=""
RUN if [ -n "$AGENT_GATEWAY_ROOT_CERTIFICATES" ]; then \
      printf '%s\n' "$AGENT_GATEWAY_ROOT_CERTIFICATES" > /usr/local/share/ca-certificates/agent-gateway.crt \
      && update-ca-certificates; \
    fi
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    GRPC_DEFAULT_SSL_ROOTS_FILE_PATH=/etc/ssl/certs/ca-certificates.crt \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes -r requirements.txt

ARG AGENT
COPY serve.py .
COPY desk/ desk/
COPY ${AGENT}/ ${AGENT}/
ENV AGENT=${AGENT}

RUN useradd --system --uid 10001 agent
USER 10001
EXPOSE 8080
CMD ["python", "serve.py"]
