#!/bin/bash
# Print the packages that need a build, one per line.
#
# A package needs a build when the version in its template is not the one
# published in the repository, or when the published package no longer
# installs on current Void. The second case happens when a library it links
# to changes soname: the template then gets a revision bump (committed),
# so the rebuilt package replaces the broken one on users' systems.
#
# Before a package is built, its checksum is checked against the real source
# file. Upstream projects sometimes replace a file without a new version, and
# void-packages templates sometimes carry a checksum taken before that: the
# template then gets the new checksum (committed, with a warning in the run).
#
# Usage: ci/plan.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

# A private xbps root, so we can query both repositories without root rights.
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
xbps=(-r "$root" -c "$root/cache" -i --repository="$REPOSITORY_URL" --repository="$VOID_MIRROR")

# Sync repository $1; the first sync asks to import its signing key.
sync_repository() {
	xbps-install -S -r "$root" -c "$root/cache" -i --repository="$1" < <(yes) >/dev/null 2>&1
}

# Fix the checksum of $1 when the source file changed without a new version.
verify_checksum() {
	local package="$1" template="srcpkgs/$1/template" expected actual

	expected=$(template_checksum "$package")
	# "@" marks a checksum of the archive contents, which a download cannot verify.
	[[ "$expected" == *@* ]] && return
	if ! actual=$(distfiles_checksum "$package" 2>&1); then
		# The build downloads it again and reports the failure in detail.
		echo "::warning title=$package::could not download the source to verify its checksum: $actual" >&2
		return
	fi
	[ "$actual" = "$expected" ] && return

	set_checksum "$template" "$actual"
	cp "$template" "void-packages/$template"
	commit_package "$package" "$package: update checksum, the source file changed upstream"
	echo "::warning file=$template,title=$package::the source file changed without a new version, checksum updated from $expected to $actual" >&2
}

clone_void_packages
overlay_templates

# Without our repository everything counts as unpublished, and gets rebuilt.
retry sync_repository "$REPOSITORY_URL" \
	|| echo "::warning title=plan::cannot read the published repository, rebuilding every package" >&2

# Without Void's repository the install check would see every dependency as
# missing and rebuild everything for nothing, so it is skipped instead.
void_reachable=yes
retry sync_repository "$VOID_MIRROR" || void_reachable=
[ -n "$void_reachable" ] \
	|| echo "::warning title=plan::cannot reach the Void mirror, skipping the install check" >&2

for template in srcpkgs/*/template; do
	package=$(basename "$(dirname "$template")")
	wanted="$package-$(template_version "$template")"
	published=$(xbps-query "${xbps[@]}" -R -p pkgver "$package" 2>/dev/null || true)

	if [ "$published" != "$wanted" ]; then
		echo "::notice title=$package::published ${published:-nothing}, template has $wanted" >&2
		verify_checksum "$package"
		echo "$package"
		continue
	fi

	[ -n "$void_reachable" ] || continue
	if ! output=$(xbps-install -n "${xbps[@]}" "$package" 2>&1); then
		if grep -qE 'unresolvable|MISSING' <<<"$output"; then
			revision=$(sed -n 's/^revision=//p' "$template")
			sed -i "s/^revision=.*/revision=$((revision + 1))/" "$template"
			cp "$template" "void-packages/$template"
			commit_package "$package" "$package: rebuild for library changes in Void"
			echo "::notice title=$package::no longer installs on current Void, rebuilding" >&2
			echo "$output" >&2
			verify_checksum "$package"
			echo "$package"
		else
			echo "::warning title=$package::could not check whether it still installs" >&2
			echo "$output" >&2
		fi
	fi
done
