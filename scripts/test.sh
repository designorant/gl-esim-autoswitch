#!/bin/sh
# Run every tests/*_test.lua. LUA picks the interpreter (default luajit; the router uses lua 5.1).
set -eu
cd "$(dirname "$0")/.."
LUA_PATH='src/?.lua;tests/?.lua;;'
export LUA_PATH
set -- tests/*_test.lua
if [ ! -e "$1" ]; then
  echo "FAILED: no tests/*_test.lua files found"
  exit 1
fi
exec "${LUA:-luajit}" tests/run.lua "$@"
