#!/bin/sh
# Runs the admin page's tests (tests/ui/*.test.js) with node's built-in runner. No dependencies, no package.json.
set -eu
cd "$(dirname "$0")/.."
exec node --test tests/ui/*.test.js
