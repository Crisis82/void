#!/bin/bash
# Report the outcome of a run: a table in the job summary, and one GitHub
# issue per failing package, labelled "automation". The issue is updated while
# the package keeps failing and closed as soon as it goes through.
#
# Needs GH_TOKEN, RUN_URL, the reports/ written by the other scripts, and
# from the workflow: PLANNED (JSON list of the packages planned for a build)
# and UPDATE_RESULT, BUILD_RESULT, PUBLISH_RESULT (the result of each job).
#
# Usage: ci/report.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

export GH_REPO="${GITHUB_REPOSITORY:-Crisis82/void}"
summary="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
planned=$(jq -r '.[]' <<<"${PLANNED:-[]}")

# A job that failed without a report stopped in a way the scripts did not foresee.
for job in update build publish; do
	result_variable="${job^^}_RESULT"
	if [ "${!result_variable:-}" = failure ] && [ -z "$(ls "reports/$job" 2>/dev/null)" ]; then
		fail repository "$job" \
			"the $job job stopped unexpectedly." \
			"this repository's CI scripts, or GitHub" \
			"ci/$job.sh (see the run log)"
	fi
done

retry gh label create automation --color B60205 --force \
	--description "Opened and closed by the update workflow" >/dev/null
open_issues=$(retry gh issue list --label automation --state open --json number,title --limit 100)

# Open or update the issue of $1 with the reports in $2..., or close it when there are none.
sync_issue() {
	local title="$1: automatic update failing" number body
	shift
	number=$(jq -r --arg title "$title" '.[] | select(.title == $title) | .number' <<<"$open_issues")

	if [ "$#" -gt 0 ]; then
		body="$(cat "$@")"$'\n\n'"[Run log]($RUN_URL)"$'\n\n'"This issue closes by itself when the next run goes through."
		if [ -n "$number" ]; then
			retry gh issue edit "$number" --body "$body" >/dev/null
		else
			retry gh issue create --title "$title" --label automation --body "$body" >/dev/null
		fi
	elif [ -n "$number" ]; then
		retry gh issue close "$number" --comment "Fixed in $RUN_URL" >/dev/null
	fi
}

# A package counts as checked when the update job ran and, if it was planned,
# its build ran too: only then is a missing report a success.
checked() {
	[ "${UPDATE_RESULT:-}" = success ] || return 1
	grep -qx "$1" <<<"$planned" || return 0
	[ "${BUILD_RESULT:-}" = success ] || [ "${BUILD_RESULT:-}" = failure ]
}

{
	echo "| Package | Result |"
	echo "|---|---|"
} >> "$summary"

for template in srcpkgs/*/template; do
	package=$(basename "$(dirname "$template")")
	reports=(reports/*/"$package.md")

	if [ -e "${reports[0]}" ]; then
		stages=$(printf '%s\n' "${reports[@]}" | cut -d/ -f2 | paste -sd,)
		echo "| $package | failed ($stages) |" >> "$summary"
		sync_issue "$package" "${reports[@]}"
	elif checked "$package"; then
		if grep -qx "$package" <<<"$planned"; then
			echo "| $package | built |" >> "$summary"
		else
			echo "| $package | up to date |" >> "$summary"
		fi
		sync_issue "$package"
	else
		echo "| $package | not checked |" >> "$summary"
	fi
done

reports=(reports/*/repository.md)
if [ -e "${reports[0]}" ]; then
	echo "| repository | failed |" >> "$summary"
	sync_issue repository "${reports[@]}"
elif [ "${PUBLISH_RESULT:-}" = success ]; then
	sync_issue repository
fi
