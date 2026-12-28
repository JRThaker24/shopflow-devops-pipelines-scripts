#!/usr/bin/env bash

# Steps of the release pipeline. Usage: release.sh <step>
# Pipeline variables arrive as UPPERCASE environment variables (namespace -> NAMESPACE).
#
# Note on safety: always write  x=$(kubectl ...)  on its own line. Then "set -e" stops the script
# if kubectl fails. Inside [ -n "$(kubectl ...)" ] the failure would be silently ignored.
set -euo pipefail

fail() { echo "ERROR: $*" >&2; exit 1; }
# Makes a value available to later pipeline steps.
set_var() { echo "##vso[task.setvariable variable=$1]$2"; }

check_cluster() {
  local nodes
  nodes=$(kubectl get nodes -o name)
  [[ "$nodes" == node/aks-* ]] || fail "kubectl is not pointing at the AKS cluster"
  echo "Connected to AKS"
}

resolve_tag() {
  local tag=${REQUESTED_TAG:-latest-build}
  if [ "$tag" = "latest-build" ]; then tag=$BUILD_RUN_NAME; fi
  [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-f]{7})?$ ]] || fail "'$tag' is not a tag like 1.0.5"
  docker manifest inspect "$IMAGEREPOSITORY:$tag" >/dev/null || fail "$IMAGEREPOSITORY:$tag not found in GHCR"
  echo "Image tag: $tag"
  set_var tag "$tag"
}

pick_slot() {
  local found live slot
  found=$(kubectl get ingress shopflow -n "$NAMESPACE" --ignore-not-found -o name)
  if [ -z "$found" ]; then
    slot=blue   # nothing is serving users yet
  else
    live=$(kubectl get ingress shopflow -n "$NAMESPACE" \
      -o jsonpath='{.metadata.annotations.shopflow\.io/active-slot}')
    case "$live" in
      blue) slot=green ;;
      green) slot=blue ;;
      *) fail "Ingress has no valid active-slot annotation; stopping so the live slot is not overwritten" ;;
    esac
  fi
  echo "Deploying to the inactive slot: $slot"
  set_var slot "$slot"
}

deploy() {
  local release="shopflow-$SLOT" found
  # A slot that is being changed is no longer "verified".
  found=$(kubectl get statefulset "$release" -n "$NAMESPACE" --ignore-not-found -o name)
  if [ -n "$found" ]; then
    kubectl annotate statefulset "$release" -n "$NAMESPACE" \
      shopflow.io/deployment-sequence- shopflow.io/deployment-timestamp- shopflow.io/image-tag-
  fi
  helm upgrade --install "$release" "$CHART_DIR" \
    --namespace "$NAMESPACE" \
    -f values-aks.yaml \
    --set-string image.repository="$IMAGEREPOSITORY" \
    --set-string image.tag="$TAG" \
    --set-string app.deploymentColor="$SLOT" \
    --set ingress.enabled=false \
    --wait --timeout 10m
}

verify() {
  local release="shopflow-$SLOT" selector min ready phases restarts value attempt
  selector="app.kubernetes.io/instance=$release"
  min=$(kubectl get hpa "$release" -n "$NAMESPACE" --ignore-not-found -o jsonpath='{.spec.minReplicas}')

  # Wait until all pods are updated and Ready (startup and readiness probes passed).
  for attempt in $(seq 1 30); do
    kubectl rollout status "statefulset/$release" -n "$NAMESPACE" --timeout=10m
    ready=$(kubectl get statefulset "$release" -n "$NAMESPACE" -o jsonpath='{.status.readyReplicas}')
    if [ "${ready:-0}" -ge "${min:-1}" ]; then break; fi
    [ "$attempt" -lt 30 ] || fail "only ${ready:-0} of ${min:-1} pods are ready"
    sleep 10
  done

  phases=$(kubectl get pvc -n "$NAMESPACE" -l "$selector" -o jsonpath='{.items[*].status.phase}')
  [ -n "$phases" ] || fail "no PVC found for $release"
  for value in $phases; do [ "$value" = "Bound" ] || fail "a PVC is $value, not Bound"; done

  # A restart means a startup or liveness probe failed, or the application crashed.
  restarts=$(kubectl get pods -n "$NAMESPACE" -l "$selector" \
    -o jsonpath='{.items[*].status.containerStatuses[*].restartCount}')
  for value in $restarts; do [ "$value" = "0" ] || fail "a container restarted $value time(s)"; done

  kubectl get pods,pvc -n "$NAMESPACE" -l "$selector"
}

record() {
  local release="shopflow-$SLOT" now
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  # Written only after every check passed. The switch pipeline trusts only these.
  kubectl annotate statefulset "$release" -n "$NAMESPACE" --overwrite \
    shopflow.io/deployment-sequence="$BUILD_BUILDID" \
    shopflow.io/deployment-timestamp="$now" \
    shopflow.io/image-tag="$TAG"
  printf '{"slot":"%s","imageTag":"%s","chartVersion":"%s","sequence":"%s","time":"%s"}\n' \
    "$SLOT" "$TAG" "$CHARTVERSION" "$BUILD_BUILDID" "$now" \
    > "$BUILD_ARTIFACTSTAGINGDIRECTORY/deployment.json"
  echo "$release verified. Users still see the old slot until you run a switch pipeline."
}

case "${1:-}" in
  check-cluster) check_cluster ;;
  resolve-tag) resolve_tag ;;
  pick-slot) pick_slot ;;
  deploy) deploy ;;
  verify) verify ;;
  record) record ;;
  *) fail "unknown step '${1:-}'" ;;
esac
