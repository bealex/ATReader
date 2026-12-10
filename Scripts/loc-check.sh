#!/usr/bin/env bash
#
# loc-check.sh — the strings of the String Catalogs with no translation, or waiting for review.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/locheck" "$@"
