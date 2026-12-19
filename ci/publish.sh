#!/bin/bash
# Publish the packages in out/ to the GitHub release that serves the repository.
#
# The repository is rebuilt from the files already in the release, with the
# new packages in place of the old ones, and the index is signed again.
# New files are uploaded first and old ones deleted last, so the published
# index never points to a missing file.
#
# Needs GH_TOKEN for gh, PRIV_KEY with the signing key, and XBPS_PASSPHRASE
# if the key has a passphrase.
#
# Usage: ci/publish.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

TAG=repository-x86_64
SIGNER="Crisis82 <crisis82@users.noreply.github.com>"
export GH_REPO="${GITHUB_REPOSITORY:-Crisis82/void}"

if [ -z "${PRIV_KEY:-}" ]; then
	fail repository publish \
		"the repository signing key is missing." \
		"this repository's settings" \
		"secret PRIV_KEY, in Settings > Secrets and variables > Actions"
	exit 1
fi

# Packages built in this run replace their old files; packages no longer in
# srcpkgs/ are dropped. Decide from the file names, before downloading anything.
declare -A rebuilt=()
new_files=()
for file in out/*.xbps; do
	[ -e "$file" ] || continue
	rebuilt[$(xbps-uhelper getpkgname "$(basename "$file" .x86_64.xbps)")]=1
	new_files+=("$(basename "$file")")
done

if ! retry gh release view "$TAG" >/dev/null 2>&1; then
	retry gh release create "$TAG" --title "Binary repository for x86_64" \
		--notes "Add it with: repository=https://github.com/$GH_REPO/releases/download/$TAG"
fi
kept=()
dropped=0
assets=$(retry gh release view "$TAG" --json assets --jq '.assets[].name')
while read -r asset; do
	package=$(xbps-uhelper getpkgname "$(basename "$asset" .x86_64.xbps)")
	if [ -n "${rebuilt[$package]:-}" ]; then
		continue
	elif [ -d "srcpkgs/$package" ]; then
		kept+=("$asset")
	else
		dropped=1
	fi
done < <(grep '\.xbps$' <<<"$assets")

if [ "${#new_files[@]}" -eq 0 ] && [ "$dropped" -eq 0 ]; then
	echo "Nothing to publish."
	exit 0
fi

repo=$(mktemp -d)
key=$(mktemp)
trap 'rm -rf "$repo" "$key"' EXIT
printf '%s\n' "$PRIV_KEY" > "$key"

for asset in "${kept[@]}"; do
	retry gh release download "$TAG" --clobber --dir "$repo" --pattern "$asset" --pattern "$asset.sig2"
done

# Index and sign. Only the new packages need a signature; the others keep theirs.
for file in "${new_files[@]}"; do
	cp "out/$file" "$repo/"
done
cd "$repo"
xbps-rindex --add ./*.xbps
xbps-rindex --sign --signedby "$SIGNER" --privkey "$key" "$repo"
for file in "${new_files[@]}"; do
	xbps-rindex --sign-pkg --privkey "$key" "$file"
done

# Upload packages first, then the index, then delete what is no longer used.
for file in "${new_files[@]}"; do
	retry gh release upload "$TAG" --clobber "$file" "$file.sig2"
done
retry gh release upload "$TAG" --clobber ./*-repodata
assets=$(retry gh release view "$TAG" --json assets --jq '.assets[].name')
while read -r asset; do
	[ -e "$asset" ] || retry gh release delete-asset "$TAG" "$asset" --yes
done <<<"$assets"

echo "Published: ${new_files[*]:-no new packages}"
