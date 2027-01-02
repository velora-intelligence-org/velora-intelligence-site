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
mkdir -p docs digital-products
printf 'initial\n' > docs/guide.md
printf 'initial\n' > digital-products/guide.md
printf '<h1>Velora</h1>\n' > index.html
git add .
git commit -qm initial
base=$(git rev-parse HEAD)

printf 'updated documentation\n' > docs/guide.md
git add docs/guide.md
git commit -qm 'documentation only'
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

printf 'updated product content\n' > digital-products/guide.md
git add digital-products/guide.md
git commit -qm 'digital product markdown change'
product_commit=$(git rev-parse HEAD)
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$docs_commit" \
  VERCEL_GIT_COMMIT_SHA="$product_commit" sh "$script"

printf '<h1>Updated</h1>\n' > index.html
git add index.html
git commit -qm 'site change'
site_commit=$(git rev-parse HEAD)
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$product_commit" \
  VERCEL_GIT_COMMIT_SHA="$site_commit" sh "$script"

mkdir -p supabase/functions/example
printf 'export const ok = true;\n' > supabase/functions/example/index.ts
git add .
git commit -qm 'function change'
function_commit=$(git rev-parse HEAD)
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$site_commit" \
  VERCEL_GIT_COMMIT_SHA="$function_commit" sh "$script"

expect_status 1 env VERCEL_ENV=production VERCEL_GIT_PREVIOUS_SHA="$base" \
  VERCEL_GIT_COMMIT_SHA="$docs_commit" sh "$script"
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_COMMIT_SHA="$docs_commit" sh "$script"
expect_status 1 env VERCEL_ENV=preview VERCEL_GIT_PREVIOUS_SHA="$base" \
  VERCEL_GIT_COMMIT_SHA=0000000000000000000000000000000000000000 sh "$script"

printf 'PASS: only docs-tree-only previews are skipped; product, site, function, production, and invalid-metadata cases build\n'
