#!/bin/sh
# Decides whether there is something to publish: is NVFD's newest release newer than ours?
#   usage: next-release.sh <NVFD's newest release tag> <package revision>
#          with our own release tags on stdin, one per line, in any order
# Prints, for $GITHUB_OUTPUT:
#   build=true|false   whether to publish
#   tag=, version=     the release to publish: NVFD's own tag, with +r<revision> if the revision isn't 0, and the same
#                      without the v as the package's version
#   previous=          the NVFD release behind our newest one, or nothing
# Exits non-zero, printing none of it, on a tag that can't be a package version.
set -eu

upstream=${1:?"usage: next-release.sh <NVFD's newest release tag> <package revision> <our tags"}
revision=${2:?"usage: next-release.sh <NVFD's newest release tag> <package revision> <our tags"}

version=${upstream#v}
if [ "$upstream" != "v$version" ] || ! dpkg --validate-version "$version"; then
    echo "NVFD's newest release is tagged \"$upstream\", which isn't v<version>" >&2
    exit 1
fi
[ "$revision" = 0 ] || version="$version+r$revision"

ours=
while read -r tag; do
    [ -n "$tag" ] || continue
    if [ -z "$ours" ] || dpkg --compare-versions "${tag#v}" gt "$ours"; then
        ours=${tag#v}
    fi
done

if [ -z "$ours" ] || dpkg --compare-versions "$version" gt "$ours"; then
    build=true
else
    build=false
fi

echo "build=$build"
echo "tag=v$version"
echo "version=$version"
echo "previous=${ours:+v${ours%+r*}}"
