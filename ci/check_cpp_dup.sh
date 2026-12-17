#!/usr/bin/env bash
set -euo pipefail
base=$(git merge-base "$1" "$2")
head=$2
pmd_version=7.30.0
pmd_sha256=14fbf34dbcb51e895e27c33898cd6d7e9d028b1cc22ae23a5e8b100f7538446e
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

url="https://github.com/pmd/pmd/releases/download/pmd_releases%2F$pmd_version"
curl -sSfL --retry 3 -o "$work/pmd.zip" "$url/pmd-dist-$pmd_version-bin.zip"
echo "$pmd_sha256  $work/pmd.zip" | sha256sum -c - > /dev/null
unzip -q "$work/pmd.zip" -d "$work"

cpd() (
  dir="$work/$1"
  mkdir -p "$dir"
  git archive "$2" src include | tar -x -C "$dir"
  cd "$dir"
  "$work/pmd-bin-$pmd_version/bin/pmd" cpd --minimum-tokens 100 --language cpp \
    --dir src --dir include --exclude include/vecmath \
    src/parser/ds_lexer.cpp src/parser/ds_parser.cpp src/parser/ds_parser.hpp \
    src/parser/ds2_lexer.cpp src/parser/ds2_parser.cpp src/parser/ds2_parser.hpp \
    --format text --no-fail-on-error --no-fail-on-violation 2> /dev/null \
    | sed -nE "/^(Found a|Starting at)/{s#$dir/##;s/line [0-9]+ of/line of/;p}"
)

cpd base "$base" > "$work/base.txt"
cpd head "$head" > "$work/head.txt"
before=$(grep -c '^Found a' "$work/base.txt" || true)
after=$(grep -c '^Found a' "$work/head.txt" || true)
echo "C++ clones of 100+ tokens: $before before, $after after"
[ "$after" -le "$before" ] && exit 0
diff "$work/base.txt" "$work/head.txt" || true
if git log --format=%B "$base..$head" | grep -m1 '^Allow-Cpp-Clone:'; then
  exit 0
fi
echo "::error::New C++ clone: fold it into one implementation, or add an" \
  "'Allow-Cpp-Clone: <reason>' line to a commit message"
exit 1
