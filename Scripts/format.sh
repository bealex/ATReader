#!/usr/bin/env bash
#
# format.sh — formats the Swift sources with the shared devtools; --check reports instead.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/swiftstyle" format "$@"
