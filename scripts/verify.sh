#!/usr/bin/env bash
# Local verification for FinSim contributors.
#
# Runs local checks that overlap with CI:
#   1. Spotless formatting check (./gradlew spotlessCheck)
#   2. Gradle tests (./gradlew test)
#   3. DCO sign-off for every commit in the selected range
#   4. Spectral OpenAPI lint when npx is available
#   5. Web Simulation Cockpit checks (web/: typecheck, Vitest, Vite build) when npm is available
#
# Usage (from anywhere inside the repository):
#   bash scripts/verify.sh
#
# The script stops at the first failing check and exits non-zero.
# Gradle and npm output are shown as-is so failures can be investigated directly.

set -u

# Always run from the repository root, wherever the script is invoked from.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

resolve_dco_base() {
  local candidate
  local branch
  local explicit_base="${FINSIM_BASE_REF:-}"
  local -a candidates=()

  if [ -n "$explicit_base" ]; then
    candidates=("$explicit_base")
  elif [ -n "${GITHUB_BASE_REF:-}" ]; then
    branch="$GITHUB_BASE_REF"
    candidates=("upstream/$branch" "origin/$branch" "$branch")
  else
    candidates=(upstream/main origin/main main)
  fi

  for candidate in "${candidates[@]}"; do
    if ! git rev-parse --verify --quiet "${candidate}^{commit}" >/dev/null 2>&1; then
      if [ -n "$explicit_base" ]; then
        echo "FINSIM_BASE_REF '$candidate' does not resolve to a commit." >&2
        return 2
      fi
      continue
    fi

    if ! git merge-base "$candidate" HEAD >/dev/null 2>&1; then
      if [ -n "$explicit_base" ]; then
        echo "FINSIM_BASE_REF '$candidate' has no valid comparison range with HEAD." >&2
        return 2
      fi
      continue
    fi

    printf '%s\n' "$candidate"
    return 0
  done

  if [ -n "$explicit_base" ]; then
    echo "FINSIM_BASE_REF '$explicit_base' cannot be used for a comparison range." >&2
    return 2
  fi
  return 1
}

echo "== [1/5] Formatting check (./gradlew spotlessCheck) =="
if ! ./gradlew spotlessCheck; then
  echo "Formatting check failed." >&2
  echo "Run ./gradlew spotlessApply to fix formatting issues." >&2
  exit 1
fi
echo "Formatting check passed."

echo "== [2/5] Tests (./gradlew test) =="
if ! ./gradlew test; then
  echo "Tests failed." >&2
  echo "Inspect the Gradle test output above to find the failing test." >&2
  exit 1
fi
echo "Tests passed."

echo "== [3/5] DCO sign-off check =="
if ! shallow="$(git rev-parse --is-shallow-repository)"; then
  echo "Could not determine whether this repository is shallow; DCO check cannot continue." >&2
  exit 1
fi
if [ "$shallow" = "true" ]; then
  echo "WARNING: this is a shallow clone; DCO coverage is limited to locally fetched history." >&2
fi

base_ref="$(resolve_dco_base)"
resolve_status=$?
if [ "$resolve_status" -eq 0 ]; then
  echo "Checking every commit in $base_ref..HEAD (including merge commits)."
  if ! commits="$(git rev-list --topo-order --reverse "$base_ref..HEAD")"; then
    echo "Could not enumerate commits in $base_ref..HEAD; DCO check cannot continue." >&2
    exit 1
  fi
elif [ "$resolve_status" -eq 2 ]; then
  exit 1
else
  echo "No usable base ref found; checking all commits reachable from HEAD." >&2
  echo "Set FINSIM_BASE_REF to the pull request base to check a branch range." >&2
  if ! commits="$(git rev-list --topo-order --reverse HEAD)"; then
    echo "Could not enumerate commits reachable from HEAD; DCO check cannot continue." >&2
    exit 1
  fi
fi

missing=0
checked=0
while IFS= read -r sha; do
  [ -n "$sha" ] || continue
  checked=$((checked + 1))
  if ! message="$(git log -1 --format=%B "$sha")"; then
    echo "Could not read commit $sha; DCO check cannot continue." >&2
    exit 1
  fi
  if ! grep -q '^Signed-off-by: ' <<< "$message"; then
    echo "Commit $sha is missing a Signed-off-by line (use git commit -s)." >&2
    missing=1
  fi
done <<< "$commits"

if [ "$checked" -eq 0 ]; then
  echo "No commits in the selected DCO range."
fi
if [ "$missing" -ne 0 ]; then
  echo "Correct missing sign-offs before continuing." >&2
  exit 1
fi
echo "DCO sign-off check passed for $checked commit(s)."

echo "== [4/5] Spectral OpenAPI lint =="
if command -v npx >/dev/null 2>&1; then
  if ! npx --yes @stoplight/spectral-cli@6 lint --ruleset .spectral.yaml contract/finsim-v1.openapi.yaml; then
    echo "Spectral lint failed." >&2
    exit 1
  fi
  echo "Spectral lint passed."
else
  echo "Skipping Spectral lint: npx is not installed (install Node.js/npm to run it locally)." >&2
fi

echo "== [5/5] Web Cockpit checks (web/) =="
if ! command -v npm >/dev/null 2>&1; then
  echo "Skipping web/ checks: npm is not installed (install Node.js 22+ to run Cockpit checks locally)."
elif [ -f "$REPO_ROOT/web/package.json" ]; then
  (
    cd "$REPO_ROOT/web"
    if [ ! -d node_modules ]; then
      npm ci || exit 1
    fi
    npm run typecheck || exit 1
    npm run test || exit 1
    npm run build || exit 1
  )
  if [ $? -ne 0 ]; then
    echo "Web Cockpit checks failed." >&2
    echo "Run 'cd web && npm ci && npm run typecheck && npm run test && npm run build' to investigate." >&2
    exit 1
  fi
  echo "Web Cockpit checks passed."
fi

echo "All local verification checks passed."
