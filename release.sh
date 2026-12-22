#!/bin/bash
# Zips the installed app for a GitHub release. Run ./build.sh first.
set -euo pipefail
cd "$(dirname "$0")"
rm -f build/Chrome-Sidebar.zip
ditto -c -k --keepParent "/Applications/Chrome Sidebar.app" build/Chrome-Sidebar.zip
echo "build/Chrome-Sidebar.zip"
