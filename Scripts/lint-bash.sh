#!/usr/bin/env bash
#
# lint-bash.sh — lints the shell scripts with the shared devtools.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/bashstyle" lint "$@"
