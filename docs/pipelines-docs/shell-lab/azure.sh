#!/usr/bin/env bash
# A pretend Azure DevOps. It runs the REAL scripts against a pretend cluster on your computer.
# Run it from the project folder:
#   bash docs/pipelines-docs/shell-lab/azure.sh release <tag> <job number>
#   bash docs/pipelines-docs/shell-lab/azure.sh switch <latest|blue|green>
set -euo pipefail

LAB=$(cd "$(dirname "$0")" && pwd)
export LAB STATE=${STATE:-$HOME/shell-lab/state}
export PATH="$LAB/bin:$PATH" KUBECONFIG=/dev/null   # pretend tools first, and no real cluster
export NAMESPACE=shopflow IMAGEREPOSITORY=ghcr.io/example/shopflow PUBLICHOST=shop.example
export CHARTVERSION=0.4.0 CHART_DIR=chart BUILD_ARTIFACTSTAGINGDIRECTORY=$STATE
export PUBLICURL=${PUBLICURL:-http://127.0.0.1:18081}
[ "$(command -v kubectl)" = "$LAB/bin/kubectl" ] || { echo "real kubectl found, stopping" >&2; exit 1; }
mkdir -p "$STATE"

# Runs one step, then turns its ##vso lines into variables for the next steps.
step() {
  local line name
  echo "=== $*"
  if ! bash "pipelines/scripts/$1" "${@:2}" | tee "$STATE/step.log"; then
    echo "STEP FAILED: the pipeline stops here"
    exit 1
  fi
  while IFS= read -r line; do
    if [[ "$line" == "##vso[task.setvariable variable="* ]]; then
      line=${line#*variable=}
      name=$(tr '[:lower:]' '[:upper:]' <<< "${line%%]*}")
      export "$name=${line#*]}"
    fi
  done < "$STATE/step.log"
}

case "${1:-}" in
  release)
    export REQUESTED_TAG=$2 BUILD_BUILDID=$3
    step release.sh check-cluster
    step release.sh resolve-tag
    step release.sh pick-slot
    step release.sh deploy
    step release.sh verify
    step smoke-test.sh slot "$SLOT" "$TAG"
    step release.sh record
    ;;
  switch)
    python3 "$LAB/shop.py" 18081 sign &   # the pretend public website
    website=$!
    trap 'kill "$website" 2>/dev/null || true' EXIT
    step switch-ingress.sh "$2"
    ;;
  *) echo "use: azure.sh release <tag> <job number>  or  azure.sh switch <latest|blue|green>" >&2; exit 1 ;;
esac
