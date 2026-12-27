# Replaces the upstream Dockerfile, which no longer builds on current Debian.
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-flask python3-psycopg2 postgresql sudo
COPY . /app
EXPOSE 5000
ENTRYPOINT ["/bin/sh", "/app/.docker/entrypoint.sh"]
