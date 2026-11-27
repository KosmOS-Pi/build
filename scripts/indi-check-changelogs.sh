#!/bin/bash
# Compare two tags of indi-3rdparty: for each package, did the code change,
# and did the version in debian/<pkg>/changelog change?
# Usage: indi-check-changelogs.sh <old-tag> <new-tag> [pkgs.conf]
#   Run from inside a FULL clone of indi-3rdparty (not --depth 1), with tags.
#   Without pkgs.conf, every lib*/indi-* directory of the new tag is checked.
# NOT TESTED: try it first on two tags you know.
set -uo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -ge 2 ] && [ $# -le 3 ] || die "Usage: $0 <old-tag> <new-tag> [pkgs.conf]"
old=$1; new=$2; conf=${3:-}

git rev-parse --git-dir >/dev/null 2>&1 || die "Not inside a git repository"
for t in "$old" "$new"; do
	git rev-parse -q --verify "refs/tags/$t^{commit}" >/dev/null \
		|| die "Tag $t not found (full clone with tags needed)"
done

if [ -n "$conf" ]; then
	[ -f "$conf" ] || die "$conf not found"
	pkgs=$(grep -Ev '^[[:space:]]*(#|$)' "$conf")
else
	pkgs=$(git ls-tree --name-only "$new" | grep -E '^(lib|indi-)' | sort)
fi

# Version in the first line of debian/<pkg>/changelog at a given tag
changelog_version() {
	git show "$1:debian/$2/changelog" 2>/dev/null | head -n 1 \
		| sed -nE 's/^[^(]*\(([^)]*)\).*/\1/p'
}

warn=0; ok=0; same=0; info=0
for p in $pkgs; do
	ov=$(changelog_version "$old" "$p")
	nv=$(changelog_version "$new" "$p")
	if [ -z "$nv" ]; then
		echo "MISSING  $p: no debian/$p/changelog in $new"
		continue
	fi
	if [ -z "$ov" ]; then
		echo "NEW      $p $nv (not present in $old)"
		continue
	fi

	git diff --quiet "$old" "$new" -- "$p";        code=$?   # 1 = code changed
	git diff --quiet "$old" "$new" -- "debian/$p" ":(exclude)debian/$p/changelog"
	deb=$?                                                   # 1 = packaging changed

	if [ $code -eq 1 ] && [ "$ov" = "$nv" ]; then
		echo "WARN     $p $nv: code CHANGED, version unchanged"
		git --no-pager diff --stat "$old" "$new" -- "$p" | sed 's/^/           /'
		git --no-pager diff --raw "$old" "$new" -- "$p" | sed 's/^/           /'
		warn=$((warn + 1))
	elif [ $code -eq 1 ]; then
		echo "ok       $p $ov -> $nv"
		ok=$((ok + 1))
	elif [ "$ov" != "$nv" ]; then
		echo "info     $p $ov -> $nv: version changed, code unchanged"
		info=$((info + 1))
	elif [ $deb -eq 1 ]; then
		echo "info     $p $nv: debian/ changed (not the changelog), version unchanged"
		info=$((info + 1))
	else
		same=$((same + 1))
	fi
done

echo
if ! git diff --quiet "$old" "$new" -- cmake_modules; then
	echo "NOTE: cmake_modules changed: it is shared, it may affect every package."
fi
echo "Summary $old -> $new: $warn WARN, $ok ok, $info info, $same unchanged"
[ $warn -eq 0 ]
