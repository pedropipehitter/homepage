#!/usr/bin/env bash
# Fills a fresh Kimai container with the fixed entries that contract.test.jsx expects.
# Usage: seed.sh <kimai container> <db container> <base url> <api token>
# Exits 3 when the token can't be stored. That relies on Kimai's own tables, not on
# anything the widget uses, so it says nothing about the widget.
set -euo pipefail
app=$1 db=$2 url=$3 token=$4

store_token() {
  local hash
  hash=$(docker exec -e T="$token" -w /opt/kimai "$app" \
    php -r 'require "vendor/autoload.php"; echo App\Entity\AccessToken::hashToken(getenv("T"));') || return 1
  docker exec -e MYSQL_PWD=kimai "$db" mysql -ukimai kimai -e \
    "INSERT INTO kimai2_access_token (user_id, token, name) SELECT id, '$hash', 'contract' FROM kimai2_users LIMIT 1"
}
store_token || exit 3

post() {
  curl -sS --fail-with-body -X POST "$url/api/$1" \
    -H "Authorization: Bearer $token" -H "Content-Type: application/json" -d "$2"
}
id() { python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])'; }

customer=$(post customers '{"name":"Contract customer","country":"US","currency":"USD","timezone":"UTC","visible":true}' | id)
project=$(post projects "{\"name\":\"Contract project\",\"customer\":$customer,\"visible\":true}" | id)
activity=$(post activities "{\"name\":\"Contract activity\",\"project\":$project,\"visible\":true}" | id)

entry() {
  post timesheets "{\"project\":$project,\"activity\":$activity,\"begin\":\"$1\"${2:+,\"end\":\"$2\"}}" >/dev/null
}
entry 2026-03-01T10:00:00 2026-03-01T14:00:00 # Sunday: last week, must not count
entry 2026-03-02T09:00:00 2026-03-02T11:00:00 # Monday: counts for the week
entry 2026-03-04T08:00:00 2026-03-04T09:30:00 # Wednesday: counts for today and the week
entry 2026-03-04T11:00:00                     # still running
