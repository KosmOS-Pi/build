#!/bin/bash
# Check that no KosmOS package is shadowed by a higher version in Debian.
# Takes every binary package of a KosmOS codename and compares it with the
# package of the same name in Debian trixie (if any).
# Usage: debian-check-versions.sh [-c codename] [-b base] [-m mirror] [pkg...]
#   -c  KosmOS codename to check (default: trixie-testing)
#   -b  KosmOS repo base on the server (default: trixie)
#   -m  Debian mirror (default: http://deb.debian.org/debian)
#   pkg...  optional: check only these names
# Env: VERBOSE=1 = print a line for every package, not only the problems
# Needs: curl, xz, awk, dpkg.
# Output lines:
#   SHADOWED  Debian version is higher than ours: apt prefers Debian
#   EQUAL     same version: apt cannot tell them apart
#   ok        ours is higher than Debian (only with VERBOSE=1)
#   no-debian not in Debian (only with VERBOSE=1)
# Exit status 0 only if there are no SHADOWED or EQUAL lines.
# NOT TESTED: try it first with a few packages (e.g. indi-sx indi-limesdr).
set -uo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

codename=trixie-testing
base=trixie
mirror=http://deb.debian.org/debian

while getopts "c:b:m:" opt; do
	case $opt in
		c) codename=$OPTARG ;;
		b) base=$OPTARG ;;
		m) mirror=$OPTARG ;;
		*) die "Usage: $0 [-c codename] [-b base] [-m mirror] [pkg...]" ;;
	esac
done
shift $((OPTIND - 1))

for c in curl xz awk dpkg; do
	command -v "$c" >/dev/null || die "Missing command: $c"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# --- KosmOS side: every package of the codename ----------------------------
url="https://deb.kosmos-pi.org/$base/dists/$codename/main/binary-arm64/Packages"
echo "KosmOS: $url" >&2
curl -fsS "$url" -o "$work/Packages" || die "Cannot download $url"
awk '/^Package: / { p=$2 }
     /^Version: / { if (p != "") print p, $2 }
     /^$/         { p="" }' "$work/Packages" | sort -u > "$work/ours.txt"
if [ $# -gt 0 ]; then
	printf '%s\n' "$@" | sort -u > "$work/only"
	awk 'NR==FNR { w[$1]=1; next } $1 in w' "$work/only" "$work/ours.txt" > "$work/o2"
	mv "$work/o2" "$work/ours.txt"
fi
[ -s "$work/ours.txt" ] || die "No packages found in $codename"
echo "KosmOS: $(wc -l < "$work/ours.txt") packages" >&2

# --- Debian side: only the names we have -----------------------------------
cut -d' ' -f1 "$work/ours.txt" | sort -u > "$work/wanted"
extract() {
	awk 'NR==FNR { want[$1]=1; next }
	     /^Package: / { p=$2 }
	     /^Version: / { if (p in want) print p, $2 }
	     /^$/         { p="" }' "$work/wanted" -
}

: > "$work/debian.txt"
sources=(
	"$mirror/dists/trixie"
	"$mirror/dists/trixie-updates"
	"${mirror%/debian}/debian-security/dists/trixie-security"
)
for s in "${sources[@]}"; do
	for comp in main contrib non-free non-free-firmware; do
		for arch in arm64 all; do
			u="$s/$comp/binary-$arch/Packages.xz"
			# A missing file is normal (e.g. no binary-all in some components)
			curl -fsS "$u" 2>/dev/null | xz -dc 2>/dev/null | extract >> "$work/debian.txt" || true
		done
	done
done
echo "Debian: $(wc -l < "$work/debian.txt") entries with the same name" >&2
[ -s "$work/debian.txt" ] || echo "WARNING: nothing found in Debian: network problem?" >&2

# Highest version for each name (a name can appear in several suites)
declare -A OURS DEB
while read -r n v; do
	if [ -z "${OURS[$n]:-}" ] || dpkg --compare-versions "$v" gt "${OURS[$n]}"; then OURS[$n]=$v; fi
done < "$work/ours.txt"
while read -r n v; do
	if [ -z "${DEB[$n]:-}" ] || dpkg --compare-versions "$v" gt "${DEB[$n]}"; then DEB[$n]=$v; fi
done < "$work/debian.txt"

# --- Compare ---------------------------------------------------------------
shadowed=0; equal=0; ok=0; nodeb=0
for n in $(printf '%s\n' "${!OURS[@]}" | sort); do
	o=${OURS[$n]}
	d=${DEB[$n]:-}
	if [ -z "$d" ]; then
		nodeb=$((nodeb + 1))
		[ -n "${VERBOSE:-}" ] && echo "no-debian $n $o"
	elif dpkg --compare-versions "$d" gt "$o"; then
		echo "SHADOWED  $n: Debian $d > KosmOS $o"
		shadowed=$((shadowed + 1))
	elif dpkg --compare-versions "$d" eq "$o"; then
		echo "EQUAL     $n: Debian and KosmOS both $o"
		equal=$((equal + 1))
	else
		ok=$((ok + 1))
		[ -n "${VERBOSE:-}" ] && echo "ok        $n: KosmOS $o > Debian $d"
	fi
done

echo
echo "Summary $codename vs Debian trixie: $shadowed SHADOWED, $equal EQUAL, $ok ok, $nodeb not in Debian"
[ $shadowed -eq 0 ] && [ $equal -eq 0 ]
