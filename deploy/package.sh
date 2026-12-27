#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p dist
version="v0.1.0-$(git rev-parse --short=12 HEAD)"
if ! git diff --quiet HEAD -- server web deploy contracts || [ -n "$(git ls-files --others --exclude-standard -- server web deploy contracts)" ]; then
  version="$version-dev"
fi
archive="timelog-next-$version.tar.gz"
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/app/server" "$stage/app/web" "$stage/app/contracts/v1" "$stage/deploy"
# Keep original repository, build outputs, SQLite files and secrets out of the release.
cp server/routines.test.mjs server/catalog.mjs server/routines.mjs server/notion-import.mjs server/notion-settings.mjs server/notion.mjs server/notion.test.mjs server/http.mjs server/main.mjs server/store.mjs server/store.test.mjs server/backup.mjs \
   server/backup.test.mjs server/smoke.mjs server/package.json server/package-lock.json "$stage/app/server/"
cp web/routines.mjs web/calendar.mjs web/notion-ui.mjs web/app.mjs web/gestures.mjs web/timeline.mjs web/stats.mjs web/views.css web/model.mjs web/sync.mjs web/icon.svg web/index.html \
   web/manifest.webmanifest web/style.css web/sw.js "$stage/app/web/"
sed "s/cacheName=prefix+'[^']*'/cacheName=prefix+'$version'/" web/sw.js > "$stage/app/web/sw.js"
cp contracts/v1/README.md "$stage/app/contracts/v1/"
cp deploy/Dockerfile deploy/Dockerfile.dockerignore "$stage/app/"
cp deploy/compose.notion.yaml deploy/compose.yaml deploy/Caddyfile.snippet deploy/README.md "$stage/deploy/"
sed "s/__RELEASE_ID__/$version/" deploy/.env.example > "$stage/deploy/.env.example"
printf '%s\n' "$version" > "$stage/app/RELEASE"
chmod -R a+rX "$stage"
COPYFILE_DISABLE=1 tar -czf "dist/$archive" -C "$stage" app deploy
(cd dist && shasum -a 256 "$archive" > "$archive.sha256" && cat "$archive.sha256")
