#!/usr/bin/env bash
# Decide the merge-gate verdict from a PR's formal reviews.
#
# Usage: review-verdict.sh <head_sha> <bot_login> < reviews.json
#
# stdin is the output of `gh api --paginate --slurp .../pulls/N/reviews`
# (an array of pages) or a plain reviews array.
#
# Only the latest review that was submitted by <bot_login>, against
# <head_sha>, with state APPROVED or CHANGES_REQUESTED counts.
#
# Prints the verdict and exits:
#   0  APPROVED
#   1  CHANGES_REQUESTED
#   2  NONE (no decisive review by the bot on this commit)
#  64  bad arguments
# Any other failure (malformed JSON, missing jq) is also non-zero, so a
# caller that only passes on 0 fails closed.
set -euo pipefail

if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
  echo "usage: review-verdict.sh <head_sha> <bot_login> < reviews.json" >&2
  exit 64
fi

verdict=$(jq -rs --arg sha "$1" --arg bot "$2" '
  .[0]
  | [.[] | if type == "array" then .[] else . end]
  | map(select(
      type == "object"
      and .user.login == $bot
      and .commit_id == $sha
      and (.state == "APPROVED" or .state == "CHANGES_REQUESTED")
    ))
  | sort_by(.submitted_at // "")
  | (last // {state: "NONE"})
  | .state
')

echo "$verdict"
case "$verdict" in
  APPROVED) exit 0 ;;
  CHANGES_REQUESTED) exit 1 ;;
  *) exit 2 ;;
esac
