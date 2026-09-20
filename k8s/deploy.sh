#!/bin/bash

# Deploy ares to the cluster. Run where kubectl points at the cluster (mc1, or
# a workstation with the kubeconfig).
#
#   ./deploy.sh --diff    show what would change, apply nothing
#   ./deploy.sh           apply
#
# The image is NOT built here: it is built and pushed by hand (README.md), and
# the tag is pinned in deployment.yaml. This script only reconciles the cluster
# objects with the files next to it.
#
# ConfigMap ares-nginx is generated from ../nginx.conf, so that file is the one
# place the server block lives: the Dockerfile bakes it into the image and the
# ConfigMap mounts it over that path in the running pod. Editing nginx.conf and
# running this script changes the live config without an image rebuild.

set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
NS=ares
ACT=apply
[ "${1:-}" = "--diff" ] && ACT=diff

cm() {
    kubectl -n "$NS" create configmap ares-nginx \
        --from-file=default.conf="$DIR/../nginx.conf" \
        --dry-run=client -o yaml
}

if [ "$ACT" = diff ]; then
    # kubectl diff exits 1 when something differs, which is not an error here.
    kubectl diff -f "$DIR/namespace.yaml" || true
    cm | kubectl diff -f - || true
    for f in deployment.yaml service.yaml ingress.yaml networkpolicy.yaml; do
        kubectl diff -f "$DIR/$f" || true
    done
    exit 0
fi

kubectl apply -f "$DIR/namespace.yaml"
# The ConfigMap goes first: the Deployment mounts it, and a pod that starts
# before it exists stays in ContainerCreating.
cm | kubectl apply -f -
kubectl apply -f "$DIR/deployment.yaml"
kubectl apply -f "$DIR/service.yaml"
kubectl apply -f "$DIR/ingress.yaml"
kubectl apply -f "$DIR/networkpolicy.yaml"

# A ConfigMap change alone does not restart the pod, and nginx reads its config
# only at start.
kubectl -n "$NS" rollout restart deployment/ares
kubectl -n "$NS" rollout status deployment/ares --timeout=180s
