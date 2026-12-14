#!/bin/bash
# Print the packages that need a build, one per line.
#
# A package needs a build when the version in its template is not the one
# published in the repository, or when the published package no longer
# installs on current Void. The second case happens when a library it links
# to changes soname: the template then gets a revision bump (committed),
# so the rebuilt package replaces the broken one on users' systems.
#
# Usage: ci/plan.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

# A private xbps root, so we can query both repositories without root rights.
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
xbps=(-r "$root" -c "$root/cache" -i --repository="$REPOSITORY_URL" --repository="$VOID_MIRROR")

# The first sync asks to import each repository's signing key.
yes | xbps-install -S "${xbps[@]}" >/dev/null 2>&1 || true

for template in srcpkgs/*/template; do
	package=$(basename "$(dirname "$template")")
	wanted="$package-$(template_version "$template")"
	published=$(xbps-query "${xbps[@]}" -R -p pkgver "$package" 2>/dev/null || true)

	if [ "$published" != "$wanted" ]; then
		echo "::notice title=$package::published ${published:-nothing}, template has $wanted" >&2
		echo "$package"
		continue
	fi

	if ! output=$(xbps-install -n "${xbps[@]}" "$package" 2>&1); then
		if grep -qE 'unresolvable|MISSING' <<<"$output"; then
			revision=$(sed -n 's/^revision=//p' "$template")
			sed -i "s/^revision=.*/revision=$((revision + 1))/" "$template"
			commit_package "$package" "$package: rebuild for library changes in Void"
			echo "::notice title=$package::no longer installs on current Void, rebuilding" >&2
			echo "$output" >&2
			echo "$package"
		else
			echo "::warning title=$package::could not check whether it still installs" >&2
			echo "$output" >&2
		fi
	fi
done
