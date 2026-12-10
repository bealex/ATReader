#!/usr/bin/env bash
#
# land.sh — commits a finished change: commits, corrects, checks and folds the corrections in.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/devland" "$@"
