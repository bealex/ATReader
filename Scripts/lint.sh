#!/usr/bin/env bash
#
# lint.sh — lints the Swift sources with the shared devtools; --fix corrects what it can.
#
source "$(dirname "$0")/devtools.sh" && exec "$DEVTOOLS/bin/swiftstyle" lint "$@"
