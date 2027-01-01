#!/bin/bash
# The connect walk on the live system. Secrets come from the shared checkout through dotenvx, as in scripts/data/q.sh.
here="$(cd "$(dirname "$0")" && pwd)"
cd /Users/skylar/nuke && exec dotenvx run -q -- node --no-warnings "$here/try-connect.mjs"
