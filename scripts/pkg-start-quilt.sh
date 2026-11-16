#! /bin/bash

set -e

if [ $# -lt 2 ]; then
  echo "ERROR: not enough arguments."
  echo "USAGE: $0 patch_name dest_file_path [ dest_file_path2 [...] ]"
  echo "   - patch_name      name of resulting patch file (without .patch extension)"
  echo "   - dest_file_path[2...]  path (from here) and filename of file(s) to patch."
  exit 1
fi

if [ ! -f debian/control ]; then
  echo "Script must be run from root of package."
  exit 1
fi

export QUILT_PATCHES=debian/patches
quilt new $1.patch
shift
for f in $*; do
  quilt add $f
done

echo "Now modify $*..."
read -p "...and press ENTER when done." d

quilt refresh

echo "Patch saved."
echo
