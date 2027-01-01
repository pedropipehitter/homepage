#!/usr/bin/env bash
# Looks for a newer Kimai or Homepage release and checks the widget against it.
#
#   watch.sh newest <kimai|homepage>            print the newest stable version
#   watch.sh check  <kimai|homepage> <version>  exit 0 works, 1 fails, 2 can't tell
#   watch.sh run    <kimai|homepage>            print one line: outcome and version
#
# Outcomes:
#   current       nothing newer than versions.json
#   works         the newer version passes, so the recorded version can move up
#   broken        the newer version fails and the recorded one passes in the same run
#   inconclusive  registry or network trouble, or the recorded version fails too
set -uo pipefail
root=$(git rev-parse --show-toplevel)
here=$root/.github/kimai
HOMEPAGE_REPO=${HOMEPAGE_REPO:-https://github.com/gethomepage/homepage}
KIMAI_REPO=${KIMAI_REPO:-https://github.com/kimai/kimai}

recorded() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$here/versions.json" "$1"; }

newest() {
  local repo=$KIMAI_REPO pattern='^[0-9]+\.[0-9]+\.[0-9]+$' tags
  [ "$1" = homepage ] && repo=$HOMEPAGE_REPO pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
  tags=$(git ls-remote --tags --refs "$repo") || return 1
  sed 's#.*refs/tags/##' <<<"$tags" | grep -E "$pattern" | sort -V | tail -1
}

check_kimai() (
  name=kimai-watch-$$-${RANDOM}
  image=kimai/kimai2:$1 token=contract-$RANDOM$RANDOM$RANDOM$RANDOM
  trap 'docker rm -fv "$name-app" "$name-db" >/dev/null 2>&1; docker network rm "$name" >/dev/null 2>&1' EXIT
  docker pull -q "$image" && docker pull -q mysql:8.4 || return 2
  docker network create "$name" >/dev/null || return 2
  docker run -d --name "$name-db" --network "$name" -e MYSQL_DATABASE=kimai -e MYSQL_USER=kimai \
    -e MYSQL_PASSWORD=kimai -e MYSQL_RANDOM_ROOT_PASSWORD=1 mysql:8.4 >/dev/null || return 2
  docker run -d --name "$name-app" --network "$name" -p 127.0.0.1::8001 -e TIMEZONE=UTC \
    -e DATABASE_URL="mysql://kimai:kimai@$name-db/kimai?charset=utf8mb4&serverVersion=8.4.0" \
    -e ADMINMAIL=admin@example.com -e ADMINPASS="$token" "$image" >/dev/null || return 2
  url=http://$(docker port "$name-app" 8001/tcp | head -1)
  for _ in $(seq 90); do
    curl -sf -o /dev/null "$url/en/login" && ready=1 && break
    sleep 2
  done
  [ -n "${ready:-}" ] || { echo "Kimai $1 did not start" && docker logs --tail 20 "$name-app"; return 1; }
  "$here/seed.sh" "$name-app" "$name-db" "$url" "$token"
  case $? in 0) ;; 3) return 2 ;; *) echo "Kimai $1 refused the test entries"; return 1 ;; esac
  cd "$root" && KIMAI_CONTRACT_URL=$url KIMAI_CONTRACT_TOKEN=$token TZ=UTC \
    pnpm exec vitest run src/widgets/kimai/contract.test.jsx || return 1
)

# Merges the release into a scratch copy of this branch, then tests and builds it.
check_homepage() (
  tree=$(mktemp -d)
  trap 'cd "$root"; git worktree remove --force "$tree" >/dev/null 2>&1; rm -rf "$tree"' EXIT
  # Its own ref, not FETCH_HEAD, so two checks at once can't test each other's release.
  git -C "$root" fetch -q --no-tags "$HOMEPAGE_REPO" "+refs/tags/$1:refs/kimai-watch/$1" || return 2
  release=$(git -C "$root" rev-parse "refs/kimai-watch/$1^{commit}") || return 2
  git -C "$root" worktree add -q --detach "$tree" HEAD && cd "$tree" || return 2
  git -c user.name=watch -c user.email=watch@localhost merge -q --no-edit "$release" ||
    { echo "Homepage $1 does not merge cleanly"; return 1; }
  pnpm install --frozen-lockfile --silent || return 2
  pnpm exec vitest run src/widgets/kimai src/utils/proxy/handlers/credentialed.test.js || return 1
  NEXT_TELEMETRY_DISABLED=1 pnpm build || return 1
)

run() {
  local old new status
  old=$(recorded "$1") || { echo "inconclusive unknown"; return; }
  new=$(newest "$1") && [ -n "$new" ] || { echo "inconclusive unknown"; return; }
  if [ "$(printf '%s\n' "$old" "$new" | sort -V | tail -1)" = "$old" ]; then echo "current $old"; return; fi
  "check_$1" "$new" >&2
  status=$?
  if [ $status = 0 ]; then echo "works $new"; return; fi
  if [ $status = 1 ] && "check_$1" "$old" >&2; then echo "broken $new"; else echo "inconclusive $new"; fi
}

case "${1:-}:${2:-}" in
  newest:kimai | newest:homepage | run:kimai | run:homepage) "$1" "$2" ;;
  check:kimai | check:homepage) "check_$2" "$3" ;;
  *) sed -n '2,15p' "$0" && exit 64 ;;
esac
