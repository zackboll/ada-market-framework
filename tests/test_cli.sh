#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

./build/bin/market inspect tests/fixtures/synthetic_bars.csv > "$tmp_dir/first"
./build/bin/market inspect tests/fixtures/synthetic_bars.csv > "$tmp_dir/second"
cmp "$tmp_dir/first" "$tmp_dir/second"
grep -qx 'source=synthetic' "$tmp_dir/first"
grep -qx 'feed=synthetic' "$tmp_dir/first"
grep -qx 'adjustment=raw' "$tmp_dir/first"

./build/bin/market --help > /dev/null
./build/bin/market --version > /dev/null

status=0
./build/bin/market unknown > /dev/null 2>&1 || status=$?
test "$status" -eq 2

status=0
./build/bin/market inspect "$tmp_dir/does-not-exist.csv" > "$tmp_dir/output" 2> "$tmp_dir/error" || status=$?
test "$status" -eq 1
test ! -s "$tmp_dir/output"
grep -q '^Invalid dataset:' "$tmp_dir/error"

printf '%s\n' 'CLI checks passed'
