#!/usr/bin/env bash
# Tests for shared/scripts/review-verdict.sh. Run: bash tests/review-verdict/run.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/shared/scripts/review-verdict.sh"
HEAD_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
OLD_SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
BOT="claude[bot]"
OTHER="someone-else"

failures=0

# review <login> <state> <commit_id> <seconds>: one review object. The
# seconds offset orders submitted_at, as the API returns reviews oldest first.
review() {
  jq -cn --arg l "$1" --arg s "$2" --arg c "$3" --argjson n "$4" \
    '{user: {login: $l}, state: $s, commit_id: $c,
      submitted_at: ("2026-01-01T00:00:00Z" | fromdate + $n | todate)}'
}

# As `gh api --paginate --slurp` emits: an array of pages.
slurped() { jq -cs '[.]'; }

# expect <name> <exit> <stdout>, reviews JSON on stdin.
expect() {
  local name="$1" want_rc="$2" want_out="$3" out rc
  out=$(bash "$SCRIPT" "$HEAD_SHA" "$BOT")
  rc=$?
  if [ "$rc" = "$want_rc" ] && [ "$out" = "$want_out" ]; then
    echo "ok   - $name"
  else
    echo "FAIL - $name (exit $rc, out '$out'; want exit $want_rc, out '$want_out')"
    failures=$((failures + 1))
  fi
}

review "$BOT" APPROVED "$HEAD_SHA" 1 | slurped |
  expect "approved on head passes" 0 APPROVED

review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 1 | slurped |
  expect "changes requested on head fails" 1 CHANGES_REQUESTED

review "$BOT" APPROVED "$OLD_SHA" 1 | slurped |
  expect "approved on an older commit only fails" 2 NONE

{ review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 1
  review "$OTHER" APPROVED "$HEAD_SHA" 2; } | slurped |
  expect "approval by another account after bot changes requested fails" 1 CHANGES_REQUESTED

echo '[[]]' |
  expect "no reviews fails" 2 NONE

{ review "$BOT" COMMENTED "$HEAD_SHA" 1
  review "$BOT" DISMISSED "$HEAD_SHA" 2
  review "$BOT" PENDING "$HEAD_SHA" 3; } | slurped |
  expect "comment-only, dismissed and pending reviews fail" 2 NONE

{ review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 1
  review "$BOT" APPROVED "$HEAD_SHA" 2; } | slurped |
  expect "changes requested then approved on head passes" 0 APPROVED

{ review "$BOT" APPROVED "$HEAD_SHA" 1
  review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 2; } | slurped |
  expect "approved then changes requested on head fails" 1 CHANGES_REQUESTED

{ review "$BOT" APPROVED "$HEAD_SHA" 1
  review "$BOT" DISMISSED "$HEAD_SHA" 2; } | slurped |
  expect "dismissed review is ignored, earlier approval stands" 0 APPROVED

{ review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 1
  review "$BOT" DISMISSED "$HEAD_SHA" 2; } | slurped |
  expect "dismissed review is ignored, earlier changes request stands" 1 CHANGES_REQUESTED

# A decoy: someone else's review carrying a nested object shaped like a bot approval.
review "$OTHER" COMMENTED "$HEAD_SHA" 1 |
  jq -c --arg b "$BOT" --arg s "$HEAD_SHA" \
    '. + {extra: {user: {login: $b}, state: "APPROVED", commit_id: $s}}' | slurped |
  expect "nested decoy object is not a review" 2 NONE

# More than one page (30 per page): 40 comment reviews, then the decisive one last.
{
  for i in $(seq 1 40); do review "$BOT" COMMENTED "$HEAD_SHA" "$i"; done
  review "$BOT" APPROVED "$HEAD_SHA" 41
} | jq -cs '[.[:30], .[30:]]' |
  expect "decisive review on page 2 of 2 passes" 0 APPROVED

{
  review "$BOT" APPROVED "$HEAD_SHA" 1
  for i in $(seq 2 40); do review "$BOT" COMMENTED "$HEAD_SHA" "$i"; done
  review "$BOT" CHANGES_REQUESTED "$HEAD_SHA" 41
} | jq -cs '[.[:30], .[30:]]' |
  expect "changes requested last on page 2 of 2 fails" 1 CHANGES_REQUESTED

# A plain (non-slurped) array is accepted too.
review "$BOT" APPROVED "$HEAD_SHA" 1 | jq -cs '.' |
  expect "plain reviews array passes" 0 APPROVED

# Malformed input must not pass.
echo 'not json' | expect "malformed input fails" 5 "" 2>/dev/null

# Bad arguments.
if bash "$SCRIPT" "" "$BOT" </dev/null >/dev/null 2>&1; then
  echo "FAIL - empty head sha must be rejected"; failures=$((failures + 1))
else
  echo "ok   - empty head sha is rejected"
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all tests passed"
