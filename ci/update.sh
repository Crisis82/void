#!/bin/bash
# Bring the templates in srcpkgs/ up to date, with one commit per package.
#
# Packages listed in upstream-templates.txt are copied from void-packages
# when its version is newer than ours.
# Every other package is checked with `xbps-src update-check`: when a newer
# release exists, the template gets the new version and checksum.
#
# A package that cannot be updated gets a report in reports/update/ and the
# others go on.
#
# Usage: ci/update.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

# Copy the void-packages template of $1 when it is newer than ours.
sync_from_upstream() {
	local package="$1" ours="0_0" theirs

	if ! git -C void-packages cat-file -e "HEAD:srcpkgs/$package/template" 2>/dev/null; then
		fail "$package" update \
			"void-packages has no template for this package anymore." \
			"Void (the package was removed or renamed)" \
			"upstream-templates.txt"
		return
	fi

	[ -f "srcpkgs/$package/template" ] && ours=$(template_version "srcpkgs/$package/template")
	theirs=$(template_version <(git -C void-packages show "HEAD:srcpkgs/$package/template"))
	is_newer "$theirs" "$ours" || return 0

	rm -rf "srcpkgs/$package"
	git -C void-packages archive HEAD "srcpkgs/$package" | tar -x
	commit_package "$package" "$package: update to ${theirs%_*} from void-packages"
	echo "$package: $ours -> $theirs (from void-packages)"
}

# Print the SHA256 of each distfile of $1, space separated.
distfiles_checksum() {
	local url sum sums=()

	for url in $(cd void-packages && ./xbps-src show "$1" | sed -n 's/^distfiles:\s*//p'); do
		url="${url%%>*}"  # "url>name" saves the file as name
		if ! sum=$(curl --fail --silent --show-error --location "$url" | sha256sum | cut -d' ' -f1); then
			echo "$url"
			return 1
		fi
		sums+=("$sum")
	done
	echo "${sums[*]}"
}

# Bump $1 to its latest upstream release, if there is a newer one.
check_for_update() {
	local package="$1" template="srcpkgs/$1/template" output original current latest checksum
	local version_source="homepage and distfiles in $template"

	[ -f "srcpkgs/$package/update" ] && version_source="srcpkgs/$package/update"
	if ! output=$(cd void-packages && ./xbps-src update-check "$package" 2>&1) \
		|| grep -q 'NO VERSION' <<<"$output"; then
		fail "$package" update \
			"update-check could not find any version of this package." \
			"upstream (the release page moved or changed format)" \
			"$version_source" \
			"$output"
		return
	fi

	latest=$(awk -F' -> ' 'NF == 2 { print $2 }' <<<"$output" | sed "s/^$package-//" | sort -V | tail -n1)
	[ -n "$latest" ] || return 0
	current=$(template_version "$template")
	original=$(<"$template")

	sed -i -e "s/^version=.*/version=$latest/" -e "s/^revision=.*/revision=1/" "$template"
	cp "$template" "void-packages/$template"

	if ! checksum=$(distfiles_checksum "$package" 2>&1); then
		printf '%s\n' "$original" > "$template"
		cp "$template" "void-packages/$template"
		fail "$package" update \
			"version $latest was released, but its source file could not be downloaded." \
			"upstream (the release has no file at the expected URL)" \
			"distfiles in $template" \
			"$checksum"
		return
	fi

	if [ "$(wc -w <<<"$checksum")" -gt 1 ]; then
		checksum="\"$checksum\""
	fi
	sed -i "s/^checksum=.*/checksum=$checksum/" "$template"
	cp "$template" "void-packages/$template"

	commit_package "$package" "$package: update to $latest"
	echo "$package: $current -> ${latest}_1"
}

clone_void_packages

mapfile -t upstream < <(upstream_packages)
for package in "${upstream[@]}"; do
	sync_from_upstream "$package"
done

overlay_templates
for template in srcpkgs/*/template; do
	package=$(basename "$(dirname "$template")")
	if [[ " ${upstream[*]} " != *" $package "* ]]; then
		check_for_update "$package"
	fi
done
