#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")"/../../.. && pwd)"
IMG="${IMG:?Set IMG to the pushed operator image}"
KUBECONFIG_PATH="${KUBECONFIG:-}"

if [[ -n "$KUBECONFIG_PATH" ]]; then
  export KUBECONFIG="$KUBECONFIG_PATH"
fi

if ! command -v kubectl >/dev/null 2>&1; then
  echo "ERROR: kubectl is required on PATH." >&2
  exit 1
fi

kubectl version --client >/dev/null

pushd "$ROOT_DIR" >/dev/null
make install
make deploy IMG="$IMG"
popd >/dev/null

echo "Operator deployed with image: $IMG"
