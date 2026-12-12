#!/usr/bin/env bash
# Build h2load (HTTP/3 over QUIC draft-29) for the noble VM image, once, on any
# x86_64 machine with Docker. Output: setup/faas/h2load/dist/h2load-faas-noble-x86_64.tar.gz
# Upload that file to the GitHub Release that FAAS_H2LOAD_URL in .env points to.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE=umanet-h2load-build
OUT="$SCRIPT_DIR/dist"

# BASE_IMAGE=mirror.gcr.io/library/ubuntu:24.04 ./build.sh  (if Docker Hub login fails)
docker build --build-arg BASE_IMAGE="${BASE_IMAGE:-ubuntu:24.04}" -t "$IMAGE" "$SCRIPT_DIR"
mkdir -p "$OUT"
cid=$(docker create "$IMAGE")
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker cp "$cid:/out/h2load-faas-noble-x86_64.tar.gz" "$OUT/"
(cd "$OUT" && sha256sum h2load-faas-noble-x86_64.tar.gz | tee h2load-faas-noble-x86_64.tar.gz.sha256)
