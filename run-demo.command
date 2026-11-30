#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
echo "Building Fluid Lab…"
APP="$("$ROOT/scripts/build.sh")"
open -n "$APP"
