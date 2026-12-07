#! /bin/bash

BASE=trixie
CODENAME=

declare -a SOURCES
ONLY_SRCS=no

CNT_PKGS=0

if [ "$1" = "--help" -o "$1" = "-h" ]; then
	echo
	echo "USAGE: $0 [--source-packages] [base] [codename]"
	echo
	exit 0
fi

if [ "$1" = "--source-packages" ]; then
  ONLY_SRCS=yes
  shift
 fi

[ "$1" ] && BASE="$1"

case $2 in
  old)
    CODENAME=-old
    ;;

  testing)
    CODENAME=-testing
    ;;

  *)
    ;;
esac

#curl -s https://deb.kosmos-pi.org/$BASE/dists/$BASE$CODENAME/main/binary-arm64/Packages | egrep 'Package|Version' | awk -F': ' '{ print $2 }'
#echo https://deb.kosmos-pi.org/$BASE/dists/$BASE$CODENAME
while IFS=': ' read -r key val; do
  case $key in
	Source)
	  src="$val"
	  ;;
    Package)
      pkg="$val"
      ;;
    Version)
      ver="$val"
      ;;
	"")
	  if [ "$pkg" ]; then
		CNT_PKGS=$(( CNT_PKGS + 1))
	    if [ "$src" ]; then
			srctoadd=$src
			for s in "${SOURCES[@]}"; do
				if [ "$s" = "$src" ]; then
					srctoadd=
					break
				fi
			done
			src=" [$src]"
			if [ "$srctoadd" ]; then
				SOURCES+=($srctoadd)
			fi
		else
			SOURCES+=($pkg)
		fi
		[ "$ONLY_SRCS" != "yes" ] && echo "${pkg}${src} => $ver"
	  fi
	  pkg=
	  src=
	  ver=
  esac
done < <( curl -s https://deb.kosmos-pi.org/$BASE/dists/$BASE$CODENAME/main/binary-arm64/Packages )

[ "$ONLY_SRCS" = "yes" ] && for s in "${SOURCES[@]}"; do
	echo $s
done

echo
echo "${#SOURCES[@]} source packages; $CNT_PKGS total packages"
