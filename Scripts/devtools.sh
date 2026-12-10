# shellcheck shell=bash
# Finds the shared devtools, github.com/bealex/devtools, and keeps them current. Every wrapper of this
# folder sources it; the project's settings for them are in .devtools at its root.
DEVTOOLS_PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVTOOLS="${DEVTOOLS_HOME:-$HOME/Programming/_Scripts}"
if [[ ! -f "$DEVTOOLS/lib/ensure.sh" ]]; then
  printf 'The shared devtools are missing from %s. Get them with:\n' "$DEVTOOLS" >&2
  printf '  git clone https://github.com/bealex/devtools.git "%s"\n' "$DEVTOOLS" >&2
  printf 'or set DEVTOOLS_HOME to where they are.\n' >&2
  exit 2
fi
export DEVTOOLS DEVTOOLS_PROJECT
# shellcheck source=/dev/null
source "$DEVTOOLS/lib/ensure.sh" || exit 2
