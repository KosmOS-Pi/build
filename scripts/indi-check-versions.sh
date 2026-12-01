#!/bin/bash
# Check the versions of the packages of indi-3rdparty.
# Usage:
#   indi-check-versions.sh --draft <tag> <pkgs.conf>
#       prints a first versions.tsv: detected version, K=0, N=1, '?' when it
#       cannot be detected (to be chosen by hand).
#   indi-check-versions.sh <old-tag> <new-tag> <versions.tsv> <pkgs.conf>
#       checks versions.tsv against <new-tag>.
# Run from inside a clone of indi-3rdparty with tags (blobless is enough).
# Env: OLD_VERSIONS = versions.tsv as it was for <old-tag> (exact STALE check;
#                     without it a heuristic is used)
#      VERBOSE=1    = print a line for every package, not only the problems
# versions.tsv: <package> <X> <K> <N> [note], tab separated, all columns filled.
#   package version: X[+pK]+kosmos-N~deb13 (K=0: no +pK part)
# NOT TESTED: try it first on two tags you know.
set -uo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

# One candidate version per line, taken from <pkg>/CMakeLists.txt at a tag.
cmake_candidates() {   # <tag> <pkg>
	local txt
	txt=$(git show "$1:$2/CMakeLists.txt" 2>/dev/null) || return 0
	{
		# [<PREFIX>_]VERSION_MAJOR / VERSION_MINOR, paired by prefix
		printf '%s\n' "$txt" \
		| sed -nE 's/^[[:space:]]*set[[:space:]]*\([[:space:]]*([A-Za-z0-9_]*VERSION_(MAJOR|MINOR|PATCH))[[:space:]]+"?([0-9]+)"?[[:space:]]*\).*/\1 \3/p' \
		| awk '{ n=$1
		         if (sub(/VERSION_MAJOR$/, "", n)) maj[n]=$2
		         else if (sub(/VERSION_MINOR$/, "", n)) mn[n]=$2
		         else { sub(/VERSION_PATCH$/, "", n); pt[n]=$2 } }
		       END { for (p in maj) {
		               v = maj[p] "." ((p in mn) ? mn[p] : 0)
		               if (p in pt) v = v "." pt[p]
		               print v } }'		# set(<NAME>_VERSION "x.y"), SOVERSION excluded
		printf '%s\n' "$txt" \
		| sed -nE 's/^[[:space:]]*set[[:space:]]*\([[:space:]]*([A-Za-z0-9_]*VERSION)[[:space:]]+"?([0-9][0-9A-Za-z.]*)"?[[:space:]]*\).*/\1 \2/p' \
		| grep -v 'SOVERSION ' | cut -d' ' -f2
		# project(<name> VERSION x.y)
		printf '%s\n' "$txt" \
		| sed -nE 's/^[[:space:]]*project[[:space:]]*\([^)]*[[:space:]]VERSION[[:space:]]+([0-9][0-9.]*).*/\1/pI'
	} | sort -u
}

# Sets DET (a version, AMBIGUOUS or NONE) and CAND (candidates, comma separated).
detect() {   # <tag> <pkg>
	local c n
	c=$(cmake_candidates "$1" "$2")
	n=$(printf '%s' "$c" | grep -c .)
	CAND=$(printf '%s' "$c" | paste -sd,)
	case $n in
		0) DET=NONE ;;
		1) DET=$c ;;
		*) DET=AMBIGUOUS ;;
	esac
}

# Upstream part of the version in the first line of debian/<pkg>/changelog
changelog_base() {   # <tag> <pkg>
	local v
	v=$(git show "$1:debian/$2/changelog" 2>/dev/null | head -n 1 \
		| sed -nE 's/^[^(]*\(([^)]*)\).*/\1/p')
	echo "${v%-*}"
}

git rev-parse --git-dir >/dev/null 2>&1 || die "Not inside a git repository"
tag_ok() { git rev-parse -q --verify "refs/tags/$1^{commit}" >/dev/null || die "Tag $1 not found"; }
pkg_list() { [ -f "$1" ] || die "$1 not found"; grep -Ev '^[[:space:]]*(#|$)' "$1"; }

# ---------------------------------------------------------------- draft mode
if [ "${1:-}" = "--draft" ]; then
	[ $# -eq 3 ] || die "Usage: $0 --draft <tag> <pkgs.conf>"
	tag=$2; tag_ok "$tag"
	printf '# package\tX\tK\tN\tnote\n'
	for p in $(pkg_list "$3"); do
		detect "$tag" "$p"
		cl=$(changelog_base "$tag" "$p")
		case $DET in
			NONE)      printf '%s\t?\t0\t1\tNONE: choose by hand (changelog: %s)\n' "$p" "$cl" ;;
			AMBIGUOUS) printf '%s\t?\t0\t1\tAMBIGUOUS: %s (changelog: %s)\n' "$p" "$CAND" "$cl" ;;
			*)         printf '%s\t%s\t0\t1\tcmake (changelog: %s)\n' "$p" "$DET" "$cl" ;;
		esac
	done
	exit 0
fi

# ---------------------------------------------------------------- check mode
[ $# -eq 4 ] || die "Usage: $0 <old-tag> <new-tag> <versions.tsv> <pkgs.conf>  |  $0 --draft <tag> <pkgs.conf>"
old=$1; new=$2; vfile=$3
tag_ok "$old"; tag_ok "$new"
[ -f "$vfile" ] || die "$vfile not found"
pkgs=$(pkg_list "$4")

declare -A FX FK FN OXV OKV FNOTE
while IFS=$'\t' read -r n x k r note; do
	case "$n" in ''|'#'*) continue ;; esac
	FX[$n]=$x; FK[$n]=$k; FN[$n]=$r; FNOTE[$n]=$note
done < "$vfile"

if [ -n "${OLD_VERSIONS:-}" ]; then
	[ -f "$OLD_VERSIONS" ] || die "$OLD_VERSIONS not found"
	while IFS=$'\t' read -r n x k r _; do
		case "$n" in ''|'#'*) continue ;; esac
		OXV[$n]=$x; OKV[$n]=$k
	done < "$OLD_VERSIONS"
else
	echo "NOTE: OLD_VERSIONS not set: STALE is a heuristic (it misses a second bump of K)" >&2
fi

bad=0; todo=0; info=0; ok=0; low=0
for p in $pkgs; do
	x=${FX[$p]:-}
	if [ -z "$x" ]; then
		echo "MISSING   $p: not in $vfile"; bad=$((bad + 1)); continue
	fi
	k=${FK[$p]}; r=${FN[$p]}
	if [ "$x" = "?" ]; then
		echo "TODO      $p: version not chosen yet"; todo=$((todo + 1)); continue
	fi
	if ! [[ "$x" =~ ^[0-9][0-9A-Za-z.]*$ && "$k" =~ ^[0-9]+$ && "$r" =~ ^[0-9]+$ ]]; then
		echo "INVALID   $p: bad line (X='$x' K='$k' N='$r')"; bad=$((bad + 1)); continue
	fi

	ver=$x; [ "$k" -gt 0 ] && ver="$x+p$k"; ver="$ver+kosmos-$r~deb13"

	detect "$new" "$p"; det=$DET; cand=$CAND
	cl=$(changelog_base "$new" "$p")

	# Has the code changed between the two tags? (package not in old tag: NEW)
	code=0; isnew=0
	if git cat-file -e "$old:$p" 2>/dev/null; then
		git diff --quiet "$old" "$new" -- "$p" || code=1
	else
		isnew=1
	fi

	status=ok; msg=""
	if [ $isnew -eq 1 ]; then
		status=info; msg="NEW      $p $ver: not present in $old"
	elif [ "$det" != NONE ] && [ "$det" != AMBIGUOUS ] && [ "$det" != "$x" ] \
	     && [[ "$x" != "$det."* ]]; then
		if [[ "${FNOTE[$p]:-}" == override:* ]]; then
			status=info; msg="override  $p $ver: file says $x, cmake says $det (changelog: $cl)"
		else
			status=bad; msg="MISMATCH  $p: file says $x, CMakeLists.txt says $det (changelog: $cl)"
		fi
    elif [ $code -eq 1 ]; then
		stale=0
		if [ -n "${OLD_VERSIONS:-}" ]; then
			[ "${OXV[$p]:-}" = "$x" ] && [ "${OKV[$p]:-}" = "$k" ] && stale=1
		else
			detect "$old" "$p"
			[ "$DET" = "$x" ] && [ "$k" = 0 ] && stale=1
		fi
		if [ $stale -eq 1 ]; then
			status=bad; msg="STALE     $p $ver: code CHANGED since $old, X and K unchanged: raise K (+p$((k + 1)))"
		fi
	fi

	if [ "$status" = ok ] && { [ "$det" = NONE ] || [ "$det" = AMBIGUOUS ]; }; then
		status=info; msg="manual    $p $ver: $det in cmake ($cand), changelog: $cl"
	fi

	case $status in
		bad)  echo "$msg"; bad=$((bad + 1)) ;;
		info) echo "$msg"; info=$((info + 1)) ;;
		ok)
			ok=$((ok + 1))
			if [ -n "${VERBOSE:-}" ]; then
				last=$(git log -1 --format=%h "$new" -- "$p" 2>/dev/null)
				echo "ok        $p $ver (cmake: $det, changelog: $cl, last commit: ${last:-?})"
			fi ;;
	esac

	if [ -n "$cl" ] && [[ "${FNOTE[$p]:-}" != keep:* ]] \
	   && dpkg --compare-versions "$x" lt "$cl"; then
		echo "lower     $p: X=$x is lower than the changelog ($cl)"
		low=$((low + 1))
	fi
done

# Lines of the file that are not in pkgs.conf
for n in "${!FX[@]}"; do
    [ "$n" = indi-3rdparty-all ] && continue
	printf '%s\n' "$pkgs" | grep -qxF -- "$n" \
		|| { echo "ORPHAN    $n: in $vfile but not in pkgs.conf"; bad=$((bad + 1)); }
done

echo
echo "Summary $old -> $new: $bad to fix, $todo TODO, $info info, $low lower, $ok ok"
[ $bad -eq 0 ] && [ $todo -eq 0 ]
