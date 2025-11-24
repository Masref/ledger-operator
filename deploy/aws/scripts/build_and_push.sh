#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")"/../../.. && pwd)"
IMG="${IMG:-}"
TAG="${TAG:-$(git -C "$ROOT_DIR" rev-parse --short HEAD)}"
REGION="${AWS_REGION:-}"
PROFILE="${AWS_PROFILE:-}"
PLATFORM="${PLATFORM:-linux/amd64}"

if [[ -z "$IMG" ]]; then
  if [[ -z "${AWS_ACCOUNT_ID:-}" || -z "$REGION" ]]; then
    echo "ERROR: Set IMG=<registry/repo:tag> or provide AWS_ACCOUNT_ID and AWS_REGION." >&2
    exit 1
  fi
  IMG="$AWS_ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/formance-operator:$TAG"
fi

if [[ -n "$PROFILE" ]]; then
  export AWS_PROFILE="$PROFILE"
fi

if [[ -n "$REGION" ]]; then
  if ! command -v aws >/dev/null 2>&1; then
    echo "ERROR: AWS CLI not found but AWS_REGION set. Install awscli v2." >&2
    exit 1
  fi
  REGISTRY="${IMG%%/*}"
  REPO_PATH="${IMG#*/}"
  REPOSITORY="${REPO_PATH%%:*}"
  aws --region "$REGION" ecr describe-repositories --repository-names "$REPOSITORY" >/dev/null 2>&1 || \
    aws --region "$REGION" ecr create-repository --repository-name "$REPOSITORY" >/dev/null
  aws --region "$REGION" ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
fi

pushd "$ROOT_DIR" >/dev/null

go test ./...
GOOS=${PLATFORM%%/*} GOARCH=${PLATFORM##*/} go build -o manager ./cmd/main.go

docker build --platform "$PLATFORM" -f build.Dockerfile -t "$IMG" .
docker push "$IMG"

rm -f manager
popd >/dev/null

echo "Image pushed: $IMG"
