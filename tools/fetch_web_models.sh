#!/usr/bin/env bash
# Downloads the small on-device model the browser build serves itself
# (web/models/, not committed): GitHub release downloads send no CORS
# headers, so the web app cannot fetch them from the browser directly.
#
#   tools/fetch_web_models.sh            # into web/models/
#   tools/fetch_web_models.sh build/web  # into build/web/models/
set -euo pipefail
dest="${1:-web}/models"
mkdir -p "$dest"
base="https://github.com/k2-fsa/sherpa-onnx/releases/download"
fetch() {
  local url="$1" out="$dest/$(basename "$1")"
  if [[ -s "$out" ]]; then echo "ok   $out"; return; fi
  curl -fsSL --retry 3 -o "$out.part" "$url"
  mv "$out.part" "$out"
  echo "got  $out ($(wc -c < "$out") bytes)"
}
fetch "$base/asr-models/silero_vad.onnx"
