#!/usr/bin/env bash
# switch-ingress.sh <latest|blue|green>
# Points the one shared Ingress at a colour. Never changes or deletes a StatefulSet.
set -euo pipefail

target=${1:?use latest, blue or green}
here=$(dirname "$0")
fail() { echo "ERROR: $*" >&2; exit 1; }

# annotation <kind> <name> <key>  -> value of shopflow.io/<key>, empty if missing
annotation() {
  kubectl get "$1" "$2" -n "$NAMESPACE" --ignore-not-found \
    -o jsonpath="{.metadata.annotations.shopflow\.io/$3}"
}

# Creates the shared Ingress, or changes the Service it points to.
apply_ingress() {
  kubectl apply -f - <<EOF
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: shopflow
  namespace: $NAMESPACE
  annotations:
    shopflow.io/active-slot: "$1"
spec:
  ingressClassName: traefik
  rules:
    - host: $PUBLICHOST
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: shopflow-$1
                port:
                  number: 80
EOF
}

live=$(annotation ingress shopflow active-slot)
live_version=$(annotation ingress shopflow active-version)
previous_version=$(annotation ingress shopflow previous-version)

case "$target" in
  blue|green) new=$target ;;
  latest)
    blue=$(annotation statefulset shopflow-blue deployment-sequence)
    green=$(annotation statefulset shopflow-green deployment-sequence)
    [ -n "$blue$green" ] || fail "no verified deployment yet; run the release pipeline first"
    if [ "${blue:-0}" -gt "${green:-0}" ]; then new=blue; else new=green; fi
    ;;
  *) fail "use latest, blue or green" ;;
esac

# Check the new colour before any user reaches it.
sequence=$(annotation statefulset "shopflow-$new" deployment-sequence)
[ -n "$sequence" ] || fail "shopflow-$new has no verified deployment"
tag=$(annotation statefulset "shopflow-$new" image-tag)
image=$(kubectl get statefulset "shopflow-$new" -n "$NAMESPACE" \
  -o jsonpath='{.spec.template.spec.containers[0].image}')
[ "$image" = "$IMAGEREPOSITORY:$tag" ] || fail "shopflow-$new runs $image, expected tag $tag"
kubectl rollout status "statefulset/shopflow-$new" -n "$NAMESPACE" --timeout=2m
pods=$(kubectl get endpointslices -n "$NAMESPACE" -l "kubernetes.io/service-name=shopflow-$new" \
  -o jsonpath='{.items[*].endpoints[?(@.conditions.ready==true)].targetRef.name}')
[ -n "$pods" ] || fail "Service shopflow-$new has no ready pod"
for pod in $pods; do [[ "$pod" == "shopflow-$new-"* ]] || fail "Service selects the wrong pod: $pod"; done
bash "$here/smoke-test.sh" slot "$new" "$tag"

echo "Switching traffic: ${live:-nothing} -> $new (version $tag)"
apply_ingress "$new"

if ! bash "$here/smoke-test.sh" url "$PUBLICURL" "$tag"; then
  if [ -n "$live" ] && [ "$live" != "$new" ]; then
    apply_ingress "$live"
    echo "Switched back to $live"
  fi
  fail "the public URL did not serve $tag"
fi

# Remember what was live before, for the rollback pipeline.
if [ -n "$live_version" ] && [ "$live_version" != "$tag" ]; then previous_version=$live_version; fi
kubectl annotate ingress shopflow -n "$NAMESPACE" --overwrite \
  shopflow.io/active-version="$tag" \
  shopflow.io/previous-version="$previous_version" \
  shopflow.io/switched-at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "Live: $new, version $tag (previous: ${previous_version:-none})"
