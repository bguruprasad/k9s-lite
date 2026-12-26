#!/usr/bin/env bash
# Scan the container image and this repo with Trivy. Fails when the image
# has a CRITICAL vulnerability; everything else is only reported.
#
# Usage: hack/scan-image.sh <image> [output-dir]
#   Writes image.json (all severities), image.txt (HIGH and CRITICAL) and
#   repo.txt (Dockerfile problems and leaked secrets) to output-dir.
set -eu
cd "$(dirname "$0")/.."

IMAGE=${1:?usage: hack/scan-image.sh <image> [output-dir]}
OUT=${2:-dist/trivy}
# Pinned by digest, not tag: Trivy's tags were hijacked in March 2026
# (GHSA-69fq-xp46-6x23). This is 0.77.0.
TRIVY=aquasec/trivy@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

# The scanner gets the image as a file and the repo read-only. It never sees
# the Docker socket or any credentials.
trivy() {
  docker run --rm -v "$OUT:/out" -v "$PWD:/repo:ro" "$TRIVY" \
    --cache-dir /out/cache --quiet "$@"
}

docker save "$IMAGE" -o "$OUT/image.tar"
trivy image --input /out/image.tar --scanners vuln,secret \
  --format json --output /out/image.json
trivy convert --format table --severity HIGH,CRITICAL \
  --output /out/image.txt /out/image.json
trivy fs --scanners misconfig,secret --skip-dirs dist \
  --format table --output /out/repo.txt /repo
rm -f "$OUT/image.tar"

cat "$OUT/image.txt" "$OUT/repo.txt"

trivy convert --format table --severity CRITICAL --exit-code 1 \
  /out/image.json >/dev/null || {
  echo "FAIL: the image has CRITICAL findings, see above" >&2
  exit 1
}
