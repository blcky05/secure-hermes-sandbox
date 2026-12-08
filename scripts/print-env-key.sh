#!/bin/sh
# Print the value of one variable from the repo-root .env (value only).
# Used as: sbx secret set openrouter --command "<this script> OPENROUTER_API_KEY"
# Keep this repo directory OUT of any sandbox mount.
var="${1:?usage: print-env-key.sh VAR}"
dir="$(cd "$(dirname "$0")/.." && pwd)"
grep -E "^${var}=" "$dir/.env" | tail -n1 | cut -d= -f2- | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//'
