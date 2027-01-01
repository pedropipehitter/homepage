#!/usr/bin/env bash
# Files one issue per product and version. Later runs of the same result stay quiet.
# Reads PRODUCT, OUTCOME, VERSION and RUN_URL.
set -euo pipefail

case "$OUTCOME" in
  works)
    title="$PRODUCT $VERSION works with the Kimai widget"
    body="The checks pass on $VERSION. To accept it, update .github/kimai/versions.json."
    [ "$PRODUCT" = homepage ] && body="$body Merge that release into this branch in the same change."
    ;;
  broken)
    title="$PRODUCT $VERSION breaks the Kimai widget"
    body="The checks fail on $VERSION and pass on the recorded version in the same run."
    ;;
  *)
    echo "::warning::Could not tell whether $PRODUCT $VERSION works. The next run tries again."
    exit 0
    ;;
esac

if existing=$(gh issue list --state all --limit 500 --json title --jq '.[].title'); then
  if grep -qxF "$title" <<<"$existing"; then
    echo "Already reported: $title"
    exit 0
  fi
  gh issue create --title "$title" --body "$body Run: $RUN_URL"
  exit 0
fi

# Issues are off or unavailable: a break must still be seen, so fail the run.
echo "::warning::$title. Turn on Issues to get one report per version."
[ "$OUTCOME" != broken ]
