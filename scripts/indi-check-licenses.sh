#!/bin/bash
# Check the license files of the packages of indi-3rdparty.
# Usage:
#   indi-check-licenses.sh --draft <tag> <pkgs.conf>
#       prints a first licenses.tsv: class 'unknown', label '?', current hash,
#       with the license files found in the note (to be classified by hand).
#   indi-check-licenses.sh <tag> <licenses.tsv> <pkgs.conf>
#       checks licenses.tsv against <tag>.
# Run from inside a clone of indi-3rdparty with tags (blobless is enough).
# Env: VERBOSE=1 = print a line for every package, not only the problems
# licenses.tsv: <package> <class> <label> <sha256> <verified-tag> <note>, tab
#   separated, all columns filled ('-' when empty).
#   class: open | closed-redistributable | unknown
#   sha256: of the normalized license files (LICENSE*, LICENCE*, COPYING*, EULA*,
#           any depth in <package>/), or 'none' when there are none
#   verified-tag: tag of indi-3rdparty where the license was read by hand
# NOT TESTED: try it first on a few packages.
set -uo pipefail
export LC_ALL=C

die() { echo "ERROR: $*" >&2; exit 1; }

git rev-parse --git-dir >/dev/null 2>&1 || die "Not inside a git repository"
tag_ok() { git rev-parse -q --verify "refs/tags/$1^{commit}" >/dev/null || die "Tag $1 not found"; }
pkg_list() { [ -f "$1" ] || die "$1 not found"; grep -Ev '^[[:space:]]*(#|$)' "$1"; }

# Sets FILES (array), HASH, READMES (string), DEBCOPY (yes|no) for <pkg> at <tag>.
collect() {   # <tag> <pkg>
	local tag=$1 pkg=$2 f content
	mapfile -t FILES < <(git ls-tree -r --name-only "$tag" -- "$pkg" \
		| grep -iE '(^|/)(licen[sc]e|copying|eula)[^/]*$' | sort)
	mapfile -t DEBFILES < <(git ls-tree --name-only "$tag" "debian/$pkg/" \
		| grep -E '(^|/)([^/]*\.)?copyright$' | sort)
	HASH=none
	if [ $(( ${#FILES[@]} + ${#DEBFILES[@]} )) -gt 0 ]; then
		HASH=$(
			for f in "${FILES[@]}" "${DEBFILES[@]}"; do
				printf '== %s\n' "$f"
				git show "$tag:$f" | sed -e 's/\r$//' -e 's/[[:space:]]*$//' -e '/^$/d'
			done | sha256sum | cut -d' ' -f1
		)
	fi
	READMES=""
	while IFS= read -r f; do
		content=$(git show "$tag:$pkg/$f" 2>/dev/null)
		if grep -qiE 'licen[sc]e|copyright|redistribut' <<< "$content"; then
			READMES="$READMES $f"
		fi
	done < <(git ls-tree --name-only "$tag:$pkg" 2>/dev/null | grep -iE '^readme')
	READMES=${READMES# }
	if [ ${#DEBFILES[@]} -gt 0 ]; then DEBCOPY=yes; else DEBCOPY=no; fi
}

join_by_comma() { local IFS=,; echo "$*"; }

# Sets HDR: a one-line summary of the license wording found in the source files
# of <pkg> at <tag> (hints only: they are not part of the hash).
scan_headers() {   # <tag> <pkg>
	local tag=$1 pkg=$2 label pat n out="" spdx
	local -a cats=(
		'GPL|GNU General Public License'
		'LGPL|GNU (Lesser|Library) General Public License'
		'MPL|Mozilla Public License'
		'MIT|Permission is hereby granted'
		'BSD|Redistribution and use in source and binary forms'
		'Apache|Apache License'
		'ARR|All rights reserved'
	)
	for c in "${cats[@]}"; do
		label=${c%%|*}; pat=${c#*|}
		n=$(git grep -lI -iE "$pat" "$tag" -- "$pkg" 2>/dev/null \
			| grep -viE '(^|/)(licen[sc]e|copying|eula)[^/]*$' | wc -l)
		[ "$n" -gt 0 ] && out="$out $label=$n"
	done
	spdx=$(git grep -hIoE 'SPDX-License-Identifier:[[:space:]]*[A-Za-z0-9.+() -]+' "$tag" -- "$pkg" 2>/dev/null \
		| sed -E 's/SPDX-License-Identifier:[[:space:]]*//; s/[[:space:]]+$//' | sort -u | paste -sd,)
	[ -n "$spdx" ] && out="$out spdx=$spdx"
	HDR=${out# }
	[ -n "$HDR" ] || HDR=none
}


# ---------------------------------------------------------------- scan mode
if [ "${1:-}" = "--scan" ]; then
	[ $# -eq 3 ] || die "Usage: $0 --scan <tag> <package>"
	tag=$2; p=$3; tag_ok "$tag"
	scan_headers "$tag" "$p"
	echo "$p: $HDR"
	for pat in 'GNU (Lesser|Library) General Public License' 'GNU General Public License' \
	           'Mozilla Public License' 'Permission is hereby granted' \
	           'Redistribution and use in source and binary forms' 'All rights reserved'; do
		echo "-- $pat"
		git grep -lI -iE "$pat" "$tag" -- "$p" | sed "s/^$tag://" \
			| grep -viE '(^|/)(licen[sc]e|copying|eula)[^/]*$' | head -5 | sed 's/^/     /'
	done
	exit 0
fi


# ---------------------------------------------------------------- draft mode
if [ "${1:-}" = "--draft" ]; then
	[ $# -eq 3 ] || die "Usage: $0 --draft <tag> <pkgs.conf>"
	tag=$2; tag_ok "$tag"
	printf '# package\tclass\tlabel\tsha256\tverified-tag\tnote\n'
	for p in $(pkg_list "$3"); do
		collect "$tag" "$p"
		scan_headers "$tag" "$p"
		files=$( [ ${#FILES[@]} -gt 0 ] && join_by_comma "${FILES[@]}" || echo "none" )
		note="files: $files; debian/copyright: $DEBCOPY; hdr: $HDR"
		[ -n "$READMES" ] && note="$note; readme: $READMES"
		printf '%s\tunknown\t?\t%s\t-\t%s\n' "$p" "$HASH" "$note"
	done
	exit 0
fi


# ---------------------------------------------------------------- check mode
[ $# -eq 3 ] || die "Usage: $0 <tag> <licenses.tsv> <pkgs.conf>  |  $0 --draft <tag> <pkgs.conf>"
tag=$1; lfile=$2
tag_ok "$tag"
[ -f "$lfile" ] || die "$lfile not found"
pkgs=$(pkg_list "$3")

declare -A LC LL LH LT LN
while IFS=$'\t' read -r n c l h t note; do
	case "$n" in ''|'#'*) continue ;; esac
	LC[$n]=$c; LL[$n]=$l; LH[$n]=$h; LT[$n]=$t; LN[$n]=$note
done < "$lfile"

bad=0; todo=0; info=0; ok=0
for p in $pkgs; do
	collect "$tag" "$p"
	flagged=0

	if [ "$DEBCOPY" = no ]; then
		echo "MISSING   $p: no debian/$p/copyright in $tag"
		bad=$((bad + 1)); flagged=1
	fi

	c=${LC[$p]:-}
	if [ -z "$c" ]; then
		files=$( [ ${#FILES[@]} -gt 0 ] && join_by_comma "${FILES[@]}" || echo "none" )
		echo "NEW       $p: not in $lfile (files: $files; sha256: ${HASH:0:12}${READMES:+; readme: $READMES})"
		todo=$((todo + 1)); continue
	fi

	case "$c" in
		open|closed-redistributable|unknown) ;;
		*) echo "INVALID   $p: bad class '$c'"; bad=$((bad + 1)); continue ;;
	esac

	if [ "$c" = unknown ] || [ "${LL[$p]}" = "?" ]; then
		echo "UNKNOWN   $p: license not classified yet"
		todo=$((todo + 1)); flagged=1
	fi

	if [ "${LH[$p]}" != "$HASH" ]; then
		echo "CHANGED   $p: license files differ from the recorded ones (verified on ${LT[$p]})"
		for f in "${FILES[@]}"; do echo "            now: $f"; done
		[ ${#FILES[@]} -eq 0 ] && echo "            now: no license files"
		vt=${LT[$p]}
		if [ "$vt" != "-" ] && git rev-parse -q --verify "refs/tags/$vt^{commit}" >/dev/null; then
			git --no-pager diff --stat "$vt" "$tag" -- "$p" \
				| grep -iE '(licen[sc]e|copying|eula)' | sed 's/^/            /'
		fi
		bad=$((bad + 1)); flagged=1
	fi

	if [ "$c" = closed-redistributable ] && [ "${LN[$p]:--}" = "-" ]; then
		echo "NONOTE    $p: closed-redistributable without a note on why it can be redistributed"
		todo=$((todo + 1)); flagged=1
	fi

	if [ $flagged -eq 0 ]; then
		if [ "$HASH" = none ]; then
			info=$((info + 1))
			[ -n "${VERBOSE:-}" ] && echo "nofile    $p [$c ${LL[$p]}]: no license file, as recorded"
		else
			ok=$((ok + 1))
			[ -n "${VERBOSE:-}" ] && echo "ok        $p [$c ${LL[$p]}] (${#FILES[@]} file(s), sha256 ${HASH:0:12})"
		fi
	fi
done

# Lines of the file that are not in pkgs.conf
for n in "${!LC[@]}"; do
	printf '%s\n' "$pkgs" | grep -qxF -- "$n" \
		|| { echo "ORPHAN    $n: in $lfile but not in pkgs.conf"; bad=$((bad + 1)); }
done

echo
echo "Summary $tag: $bad to fix, $todo TODO, $info no-file, $ok ok"
[ $bad -eq 0 ] && [ $todo -eq 0 ]
