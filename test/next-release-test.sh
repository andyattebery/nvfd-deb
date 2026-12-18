#!/bin/sh
# Checks scripts/next-release.sh, which decides whether there is something to publish. Needs dpkg.
#   usage: test/next-release-test.sh
set -u
cd "$(dirname "$0")/.." || exit 1
fails=0

# check <what> <NVFD's newest tag> <package revision> <our tags, space-separated> <expected lines, space-separated>
check() {
    # shellcheck disable=SC2086 # one line per tag
    got=$(printf '%s\n' $4 | scripts/next-release.sh "$2" "$3" 2>/dev/null | paste -sd ' ' -)
    if [ "$got" = "$5" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1"
        echo "      want: $5"
        echo "      got:  ${got:-nothing}"
        fails=$((fails + 1))
    fi
}

# refuse <what> <NVFD's newest tag> [our tags, space-separated]: it must exit non-zero and say nothing that a workflow could
# act on.
refuse() {
    # shellcheck disable=SC2086 # one line per tag
    if got=$(printf '%s\n' ${3:-} | scripts/next-release.sh "$2" 0 2>/dev/null) || [ -n "$got" ]; then
        echo "FAIL  $1"
        echo "      got: ${got:-exit 0}"
        fails=$((fails + 1))
    else
        echo "ok    $1"
    fi
}

dec=v1.1-20261205-114756
sep=v1.1-20260905-090752

check "nothing published yet" $dec 0 "" \
    "build=true tag=$dec version=1.1-20261205-114756 previous="
check "NVFD has a newer release" $dec 0 "$sep" \
    "build=true tag=$dec version=1.1-20261205-114756 previous=$sep"
check "already published" $dec 0 "$dec $sep" \
    "build=false tag=$dec version=1.1-20261205-114756 previous=$dec"
check "NVFD withdrew its newest release" $sep 0 "$dec $sep" \
    "build=false tag=$sep version=1.1-20260905-090752 previous=$dec"
check "our tags come in any order" $dec 0 "$sep $dec v1.1" \
    "build=false tag=$dec version=1.1-20261205-114756 previous=$dec"
check "a packaging change for a published release" $dec 1 "$dec" \
    "build=true tag=$dec+r1 version=1.1-20261205-114756+r1 previous=$dec"
check "that packaging change is published" $dec 1 "$dec $dec+r1" \
    "build=false tag=$dec+r1 version=1.1-20261205-114756+r1 previous=$dec"
check "a newer NVFD release beats an older packaging change" $dec 0 "$sep+r2" \
    "build=true tag=$dec version=1.1-20261205-114756 previous=$sep"
check "a version without a date" v1.2 0 "$dec" \
    "build=true tag=v1.2 version=1.2 previous=$dec"
check "1.10 is newer than 1.9" v1.10 0 "v1.9" \
    "build=true tag=v1.10 version=1.10 previous=v1.9"
refuse "no tag" ""
refuse "a version without the v" 1.2
refuse "a word instead of a version" vnext
refuse "a tag with a space" "v1.2 beta"
refuse "a release that sorts below a beta of itself" v1.2-20270201-000000 "$dec v1.2-beta-20270101-000000"
refuse "a version that went down" v1.1-20270301-000000 "$dec v1.1.1-20270201-000000"

if [ "$fails" -gt 0 ]; then
    echo "$fails failed"
    exit 1
fi
echo "all passed"
