# Replaces the upstream Dockerfile, which no longer builds on current Debian.
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-flask python3-pip firefox-esr cron ca-certificates curl \
 && pip3 install --break-system-packages 'selenium<4' 'urllib3<2' \
 && curl -fsSL https://github.com/mozilla/geckodriver/releases/download/v0.36.0/geckodriver-v0.36.0-linux64.tar.gz \
    | tar -xz -C /usr/bin
COPY . /app
RUN chmod +x /app/.docker/emulate_admin.py && chmod 0644 /app/.docker/emulate_cron \
 && crontab /app/.docker/emulate_cron
WORKDIR /app
EXPOSE 5000
ENTRYPOINT ["/bin/bash", "/app/.docker/entrypoint.sh"]
