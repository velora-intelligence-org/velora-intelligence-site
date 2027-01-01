#!/bin/sh
set -eu

repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT HUP INT TERM
script=$(cd "$(dirname "$0")" && pwd)/vercel-ignore-build-step.sh

cd "$repo"
git init -q
git config user.name "Velora test"
git config user.email "velora-test@example.invalid"
git config commit.gpgsign false
mkdir -p docs
printf 'initial\n' > README.md
printf 'initial\n' > docs/guide.md
printf '<h1>Velora</h1>\n' > index.html
git add .
git commit -qm initial -m 'Co-authored-by: copilot-swe-agent[bot] <198982749+Copilot@users.noreply.github.com>'
base=$(git rev-parse HEAD)

printf 'updated\n' > README.md
printf 'updated\n' > docs/guide.md
git add .
git commit -qm 'documentation only' -m 'Co-authored-by: copilot-swe-agent[bot] <198982749+Copilot@users.noreply.github.com>'
docs_commit=$(git rev-parse HEAD)

expect_status() {
  expected=$1
  shift
  set +e
  "$@"
  actual=$?
  set -e
  if [ "$actual" -ne "$expected" ]; then
    printf 'FAIL: expected exit %s, got %s: %s\n' "$expected" "$actual" "$*" >&2
    exit 1
  fi
}

expect_status 0 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$base" \
  VERCEL_GIT_COMMIT_SHA="$docs_commit" sh "$script"

printf '<h1>Updated</h1>\n' > index.html
git add index.html
git commit -qm 'site change' -m 'Co-authored-by: copilot-swe-agent[bot] <198982749+Copilot@users.noreply.github.com>'
site_commit=$(git rev-parse HEAD)
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$docs_commit" \
  VERCEL_GIT_COMMIT_SHA="$site_commit" sh "$script"

mkdir -p supabase/functions/example
printf 'export const ok = true;\n' > supabase/functions/example/index.ts
git add .
git commit -qm 'function change' -m 'Co-authored-by: copilot-swe-agent[bot] <198982749+Copilot@users.noreply.github.com>'
function_commit=$(git rev-parse HEAD)
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$site_commit" \
  VERCEL_GIT_COMMIT_SHA="$function_commit" sh "$script"

expect_status 1 env VERCEL_ENV=production VERCEL_GIT_PREVIOUS_SHA="$base" \
  VERCEL_GIT_COMMIT_SHA="$docs_commit" sh "$script"
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_COMMIT_SHA="$docs_commit" sh "$script"
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$base" \
  VERCEL_GIT_COMMIT_SHA=0000000000000000000000000000000000000000 sh "$script"

printf 'PASS: ignored-build-step skips docs-only previews and builds all other cases\n'
