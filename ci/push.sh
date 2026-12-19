#!/bin/bash
# Push the commits made by update.sh and plan.sh to branch $1.
#
# When the branch moved during the run (someone pushed meanwhile), the
# commits are rebased on it and pushed again.
#
# Usage: ci/push.sh BRANCH
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

branch="$1"

for attempt in 1 2 3; do
	git push --quiet origin "HEAD:$branch" && exit 0
	if ! git pull --quiet --rebase origin "$branch"; then
		git rebase --abort 2>/dev/null || true
		fail repository update \
			"the template updates of this run conflict with commits pushed to $branch during the run." \
			"a push that changed the same templates" \
			"the history of $branch; the next run starts from it and tries again"
		exit 1
	fi
	sleep 10
done

fail repository update \
	"the template updates could not be pushed to $branch." \
	"GitHub, or a protection rule on $branch" \
	"git push in ci/push.sh"
exit 1
