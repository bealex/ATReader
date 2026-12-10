#!/usr/bin/env bash
#
# check.sh — every check of the project in one pass; --fix corrects what the tools can first.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/devcheck" "$@"
