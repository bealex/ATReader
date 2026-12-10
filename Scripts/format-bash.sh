#!/usr/bin/env bash
#
# format-bash.sh — formats the shell scripts with the shared devtools; --check reports instead.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/bashstyle" format "$@"
