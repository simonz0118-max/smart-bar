FROM python:3.12-slim

WORKDIR /app
COPY hub /app/hub
RUN pip install --no-cache-dir "/app/hub[avatars]"

ENV SMARTBAR_HOME=/data
ENV SMARTBAR_BIND=0.0.0.0
ENV SMARTBAR_PORT=8799
ENV SMARTBAR_ALLOW_PUBLIC_BIND=1

VOLUME ["/data"]
EXPOSE 8799

HEALTHCHECK --interval=15s --timeout=3s --retries=5 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8799/health')"

CMD ["smartbar", "serve", "--bind", "0.0.0.0", "--port", "8799"]
