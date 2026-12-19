#!/bin/bash
# Build one package with xbps-src and copy the result to out/.
#
# When the build fails, reports/build/<package>.md says what went wrong,
# who caused it and where, with the end of the build log.
#
# Usage: ci/build.sh PACKAGE
set -euo pipefail
cd "$(dirname "$0")/.."
source ci/lib.sh

# Read the build log and record the most likely reason of the failure.
explain_failure() {
	local package="$1" log="$2" template="srcpkgs/$1/template" error location tail

	error=$(grep -m1 '=> ERROR' "$log" | sed 's/^=> ERROR: //') || true
	# The error is followed by a stack trace: the template frame, if any, is
	# the line to fix; otherwise the first frame is the best hint.
	location=$(grep -oPm1 ' at \Ksrcpkgs/\S+:\d+' "$log" || grep -oPm1 ' at \K\S+:\d+' "$log") || true
	tail=$(tail -n 40 "$log")

	if grep -q 'failed to fetch' "$log"; then
		fail "$package" build \
			"the source file could not be downloaded." \
			"upstream (the file was removed, or the server is down)" \
			"distfiles in $template" "$tail"
	elif grep -q 'SHA256 mismatch' "$log"; then
		fail "$package" build \
			"the downloaded source does not match the checksum in the template." \
			"upstream (the file was replaced without a new version)" \
			"checksum in $template" "$tail"
	elif grep -qE "dependency '.*' does not exist|unresolvable|MISSING:" "$log"; then
		fail "$package" build \
			"a dependency cannot be installed." \
			"Void (a dependency was renamed, removed or is broken)" \
			"depends, makedepends or hostmakedepends in $template" "$tail"
	elif [[ "$location" == srcpkgs/* ]]; then
		fail "$package" build \
			"$error" \
			"the template (its build steps no longer fit this release)" \
			"$location" "$tail"
	else
		fail "$package" build \
			"${error:-xbps-src stopped without an error message.}" \
			"the upstream source or its build system (see the log)" \
			"${location:-the log below}" "$tail"
	fi
}

package="$1"
pkgver="$package-$(template_version "srcpkgs/$package/template")"

clone_void_packages
overlay_templates
mkdir -p out

cd void-packages
# discord and spotify are restricted: xbps-src builds them only when allowed.
grep -qx 'XBPS_ALLOW_RESTRICTED=yes' etc/conf 2>/dev/null || echo 'XBPS_ALLOW_RESTRICTED=yes' >> etc/conf
if [ -n "${GITHUB_ACTIONS:-}" ]; then
	# Same chroot style as Void's own CI, which also runs in a privileged container.
	grep -qx 'XBPS_CHROOT_CMD=uchroot' etc/conf || echo 'XBPS_CHROOT_CMD=uchroot' >> etc/conf
fi

if ! bootstrap_log=$(retry ./xbps-src binary-bootstrap 2>&1); then
	cd ..
	fail "$package" build \
		"the xbps-src build environment could not be set up." \
		"Void (its mirror is unreachable or out of sync); the next run tries again" \
		"xbps-src binary-bootstrap" "$(tail -n 40 <<<"$bootstrap_log")"
	exit 1
fi

# A failed download is retried, since servers fail now and then; any other
# failure would only repeat itself.
log=$(mktemp)
for attempt in 1 2 3; do
	status=0
	./xbps-src -j "$(nproc)" pkg "$package" 2>&1 | tee "$log" || status=$?
	sed -i 's/\x1b\[[0-9;]*m//g' "$log"
	if [ "$status" -eq 0 ] || ! grep -q 'failed to fetch' "$log" || [ "$attempt" -eq 3 ]; then
		break
	fi
	echo "::warning title=$package::download failed, trying again in 30 seconds"
	sleep 30
done
cd ..

# xbps-src can report an error in a template function and still finish the
# package, so an error line in the log counts as a failure too.
if [ "$status" -ne 0 ] || grep -q '=> ERROR' "$log"; then
	explain_failure "$package" "$log"
	exit 1
fi

find void-packages/hostdir/binpkgs -name "$pkgver.*.xbps" -exec cp {} out/ \;
if ! compgen -G "out/$pkgver.*.xbps" >/dev/null; then
	fail "$package" build \
		"xbps-src finished, but no $pkgver package file was found." \
		"this repository's CI scripts" \
		"ci/build.sh"
	exit 1
fi
