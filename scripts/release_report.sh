#!/usr/bin/env bash
# The release check's only way to reach a person (#104, docs/downloads.md). Plain gh calls, no model:
#   release_report.sh fail   open one issue "Release check failed" (label `release-failed`), or comment on the
#                            open one, with the run link and the failing job and step
#   release_report.sh ok     close that issue with a comment, if one is open
# Env: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_RUN_ID, RUN_URL, and for the body REF, CHANNEL, VERSION.
# A release from our own machines (scripts/release.py) sets FAILED, the step and the reason, instead of a run's number.
set -euo pipefail
TITLE="Release check failed"
LABEL="release-failed"
repo="$GITHUB_REPOSITORY"
open=$(gh issue list --repo "$repo" --label "$LABEL" --state open --search "\"$TITLE\" in:title" --json number --jq '.[0].number // empty')
case "${1:-}" in
	fail)
		# The failing job and step, from the run's own job list (a called workflow's jobs included).
		steps="${FAILED:-}"
		[[ -n "$steps" ]] || steps=$(gh api "repos/$repo/actions/runs/$GITHUB_RUN_ID/jobs" --paginate \
			--jq '.jobs[] | select(.conclusion == "failure" or (.status == "in_progress" and ([.steps[]? | select(.conclusion == "failure")] | length > 0))) | .name as $j | ([.steps[]? | select(.conclusion == "failure") | .name] | join(", ")) as $s | "- " + $j + ": " + $s' || true)
		body=$(printf 'The release check failed.\n\n- Run: %s\n- Branch: %s (%s channel)\n- Version being released: %s\n\nFailed:\n%s\n\nThe latest channel did not move, and no Release was left behind (docs/downloads.md, "When it fails").\n' \
			"$RUN_URL" "${REF:-?}" "${CHANNEL:-?}" "${VERSION:-?}" "${steps:-"- (see the run)"}")
		gh label create "$LABEL" --repo "$repo" --color B60205 --description "The hourly desktop release check failed" 2>/dev/null || true
		if [[ -n "$open" ]]; then
			gh issue comment "$open" --repo "$repo" --body "$body"
			echo "Commented on #$open" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
		else
			url=$(gh issue create --repo "$repo" --title "$TITLE" --label "$LABEL" --body "$body")
			echo "Opened $url" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
		fi
		;;
	ok)
		if [[ -n "$open" ]]; then
			gh issue close "$open" --repo "$repo" --comment "The release check succeeded again ($RUN_URL); closing."
			echo "Closed #$open" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
		fi
		;;
	*) echo "usage: release_report.sh fail|ok" >&2; exit 2 ;;
esac
