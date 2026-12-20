#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p dist
archive=dist/timelog-web-local.tar.gz
# Deliberate allowlist. Never include the source repository or a data volume.
COPYFILE_DISABLE=1 tar -czf "$archive" \
  server/http.mjs server/main.mjs server/store.mjs server/store.test.mjs \
  server/package.json server/package-lock.json \
  web/app.mjs web/model.mjs web/sync.mjs web/icon.svg web/index.html \
  web/manifest.webmanifest web/style.css web/sw.js \
  deploy/compose.yaml deploy/Dockerfile deploy/Dockerfile.dockerignore \
  deploy/.env.example deploy/README.md contracts/v1/README.md
shasum -a 256 "$archive" > "$archive.sha256"
tar -tzf "$archive"
