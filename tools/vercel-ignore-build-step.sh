#!/bin/sh
set -eu

# Vercel skips a deployment on exit 0; any other status proceeds with a build.
# Always build production and fail open when the Git comparison is unavailable.
if [ "${VERCEL_ENV:-}" = "production" ]; then
  exit 1
fi

previous_sha=${VERCEL_GIT_PREVIOUS_SHA:-}
commit_sha=${VERCEL_GIT_COMMIT_SHA:-}
if [ -z "$previous_sha" ] || [ -z "$commit_sha" ] ||
  ! git rev-parse --verify --quiet "${previous_sha}^{commit}" >/dev/null ||
  ! git rev-parse --verify --quiet "${commit_sha}^{commit}" >/dev/null; then
  exit 1
fi

# Docs-only commits do not need a static-site preview. All code, configuration,
# workflow, and site-content changes continue through the normal build.
if git diff --quiet "$previous_sha" "$commit_sha" -- . ':!docs/**' ':!*.md'; then
  exit 0
fi

exit 1
