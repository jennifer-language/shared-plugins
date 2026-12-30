#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# The gate: formatting, no em-dashes, lint, docblocks, version pragmas and every
# test. This is what CI runs; run it before a commit. JENNIFER picks the
# interpreter.

set -eu

JENNIFER="${JENNIFER:-jennifer}"
cd "$(dirname "$0")/.."

SOURCES="src/*.j tools/*.j"
status=0

step() {
    printf '\n==> %s\n' "$1"
}

step "jennifer version"
"$JENNIFER" version

step "fmt --check"
if unformatted="$("$JENNIFER" fmt -l $SOURCES)" && [ -z "$unformatted" ]; then
    echo "all files formatted"
else
    echo "$unformatted" | sed 's/^/  needs fmt: /'
    echo "run: $JENNIFER fmt -w $SOURCES"
    status=1
fi

step "no em-dashes"
if grep -rlP '\x{2014}' --exclude=JENNIFER.md --exclude-dir=.git --exclude-dir=vendor . ; then
    echo "  the files above contain an em-dash"
    status=1
else
    echo "none"
fi

step "lint"
"$JENNIFER" lint $SOURCES || status=1

step "docblocks"
"$JENNIFER" run tools/docblock-check.j src || status=1

step "the entry module"
# jvc vendors a deck only when it has src/<name>.j, named after the deck.
entry="src/$(sed -n 's/^name = "@[^/]*\/\(.*\)"$/\1/p' deck.toml).j"
if [ -f "$entry" ]; then
    echo "$entry"
else
    echo "  $entry is missing: jvc refuses to vendor a deck without it"
    status=1
fi

step "the floor"
# Each file's version pragma is the manifest's [engines] floor.
floor="$(sed -n 's/^jennifer = "\(.*\)"$/\1/p' deck.toml)"
for m in src/*.j; do
    if ! grep -qxF "# pragma-jennifer-version: $floor" "$m"; then
        echo "  $m: its pragma-jennifer-version is not $floor"
        status=1
    fi
done
echo "$floor"

step "every module has its test"
for m in src/*.j; do
    case "$m" in *_test.j) continue ;; esac
    if [ ! -f "${m%.j}_test.j" ]; then
        echo "  $m has no ${m%.j}_test.j"
        status=1
    fi
done

step "tests"
for t in src/*_test.j; do
    if out="$("$JENNIFER" test "$t" 2>&1)"; then
        echo "ok   $t: $(echo "$out" | tail -1)"
    else
        echo "FAIL $t"
        echo "$out" | grep -v '^PASS' | sed 's/^/  /'
        status=1
    fi
done

if [ "$status" -ne 0 ]; then
    printf '\nFAILED\n'
fi
exit "$status"
