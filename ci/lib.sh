# Helpers shared by the scripts in ci/.
# Source it from the repository root.
# shellcheck disable=SC2034 # the variables are used by the scripts that source this file

REPOSITORY_URL="https://github.com/${GITHUB_REPOSITORY:-Crisis82/void}/releases/download/repository-x86_64"
VOID_MIRROR="https://repo-default.voidlinux.org/current"

# Clone void-packages once; xbps-src builds our templates from inside it.
clone_void_packages() {
	if [ ! -d void-packages ]; then
		retry git clone --quiet --depth 1 https://github.com/void-linux/void-packages.git
	fi
}

# Copy our templates over the official ones, so xbps-src sees our versions.
overlay_templates() {
	cp -Rf srcpkgs/. void-packages/srcpkgs/
}

# Print the packages whose templates come from void-packages.
upstream_packages() {
	sed -e 's/#.*//' -e '/^[[:space:]]*$/d' upstream-templates.txt
}

# Print "version_revision" of a template file.
template_version() {
	sed -n -e 's/^version=//p' -e 's/^revision=//p' "$1" | tr -d '"' | paste -sd_
}

# Succeed when version $1 is newer than version $2.
is_newer() {
	local result=0
	xbps-uhelper cmpver "$1" "$2" || result=$?
	[ "$result" -eq 1 ]
}

# Run a command up to 3 times, 30 seconds apart: mirrors and download servers
# fail now and then, and a retry costs less than a false alarm.
retry() {
	local attempt
	for attempt in 1 2 3; do
		"$@" && return 0
		[ "$attempt" -lt 3 ] && sleep 30
	done
	return 1
}

# Print the checksums written in the template of $1, space separated.
template_checksum() {
	(cd void-packages && ./xbps-src show "$1") | sed -n 's/^checksum:\s*//p' | paste -sd' '
}

# Download the distfiles of $1 and print their SHA256, space separated.
# On failure, print the URL that failed.
distfiles_checksum() {
	local url file sums=()

	file=$(mktemp)
	for url in $( (cd void-packages && ./xbps-src show "$1") | sed -n 's/^distfiles:\s*//p'); do
		url="${url%%>*}"  # "url>name" saves the file as name
		if ! retry curl --fail --silent --show-error --location --output "$file" "$url"; then
			echo "$url"
			rm -f "$file"
			return 1
		fi
		sums+=("$(sha256sum "$file" | cut -d' ' -f1)")
	done
	rm -f "$file"
	echo "${sums[*]}"
}

# Write the checksums $2 (space separated) into the template file $1,
# replacing the old value even when it spans several lines.
set_checksum() {
	local value="$2"

	[ "$(wc -w <<<"$2")" -gt 1 ] && value="\"$2\""
	awk -v value="$value" '
		inside { if (/"/) inside = 0; next }
		/^checksum=/ { print "checksum=" value; if (/^checksum="[^"]*$/) inside = 1; next }
		{ print }
	' "$1" > "$1.new"
	mv "$1.new" "$1"
}

# Commit the changes to srcpkgs/$1, if any, with message $2.
commit_package() {
	git add --all "srcpkgs/$1"
	git diff --cached --quiet || git commit --quiet --message "$2"
}

# Record why a package failed, for the run summary and for its GitHub issue.
# Usage: fail PACKAGE STAGE PROBLEM CAUSED_BY LOCATION [LOG]
fail() {
	local package="$1" stage="$2" problem="$3" caused_by="$4" location="$5" log="${6:-}"

	mkdir -p "reports/$stage"
	{
		echo "**$package**: $stage failed"
		echo
		echo "- **Problem**: $problem"
		echo "- **Caused by**: $caused_by"
		echo "- **Location**: $location"
		if [ -n "$log" ]; then
			# shellcheck disable=SC2016 # the backticks are Markdown, not a command
			printf '\n```\n%s\n```\n' "$log"
		fi
	} > "reports/$stage/$package.md"

	# With a file:line location, GitHub also shows the error on that line.
	local properties="title=$package: $stage failed"
	if [[ "$location" =~ ^([^:[:space:]]+):([0-9]+)$ ]]; then
		properties="file=${BASH_REMATCH[1]},line=${BASH_REMATCH[2]},$properties"
	fi
	echo "::error $properties::$problem Caused by $caused_by. Location: $location."
}
