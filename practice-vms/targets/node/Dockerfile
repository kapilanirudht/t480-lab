# The upstream Dockerfile now installs a libxmljs binary that needs a newer glibc
# than this image has, so compile that module from source.
FROM node:carbon
WORKDIR /app
COPY . .
RUN chmod +x entrypoint.sh && npm install --build-from-source=libxmljs
CMD ["bash", "/app/entrypoint.sh"]
