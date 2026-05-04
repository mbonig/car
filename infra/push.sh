#!/usr/bin/env bash
# Build the Godot server + Rust sidecar Docker images, log into Amazon ECR,
# and push both images. Mirrors what .github/workflows/deploy-stack.yml does
# in CI, minus the CloudFormation deploy step.
#
# Usage:
#   infra/push.sh [tag]
#
# Examples:
#   infra/push.sh                  # tag = latest
#   infra/push.sh v0.1.0           # tag = v0.1.0
#   AWS_REGION=us-west-2 infra/push.sh dev
#
# Requires: docker (with buildx), aws cli v2, valid AWS credentials.

set -euo pipefail

TAG="${1:-latest}"
AWS_REGION="${AWS_REGION:-us-east-1}"
PLATFORM="${PLATFORM:-linux/arm64}"

# Resolve repo root no matter where this is invoked from.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Sanity: tools.
command -v docker >/dev/null || { echo "ERROR: docker not on PATH" >&2; exit 1; }
command -v aws    >/dev/null || { echo "ERROR: aws cli not on PATH" >&2; exit 1; }
docker buildx version >/dev/null 2>&1 || {
  echo "ERROR: docker buildx not available (need Docker 19.03+ with buildx)" >&2
  exit 1
}

# Resolve account → registry. Doing this before the build catches credential
# issues in seconds instead of after a minutes-long Godot pull.
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

CAR_IMAGE="${ECR_REGISTRY}/car:${TAG}"
SIDECAR_IMAGE="${ECR_REGISTRY}/car-sidecar:${TAG}"

echo "==> tag       : ${TAG}"
echo "==> region    : ${AWS_REGION}"
echo "==> platform  : ${PLATFORM}"
echo "==> registry  : ${ECR_REGISTRY}"
echo

echo "==> docker login (ECR)"
aws ecr get-login-password --region "${AWS_REGION}" \
  | docker login --username AWS --password-stdin "${ECR_REGISTRY}"

# Reuse a named buildx builder so repeated runs share the cache. Idempotent.
if ! docker buildx inspect cops-builder >/dev/null 2>&1; then
  docker buildx create --name cops-builder --use >/dev/null
else
  docker buildx use cops-builder >/dev/null
fi

echo
echo "==> build & push: ${CAR_IMAGE}"
docker buildx build \
  --platform "${PLATFORM}" \
  --push \
  -t "${CAR_IMAGE}" \
  "${REPO_ROOT}"

echo
echo "==> build & push: ${SIDECAR_IMAGE}"
docker buildx build \
  --platform "${PLATFORM}" \
  --push \
  -t "${SIDECAR_IMAGE}" \
  "${REPO_ROOT}/sidecar"

echo
echo "Done."
echo "  ${CAR_IMAGE}"
echo "  ${SIDECAR_IMAGE}"
