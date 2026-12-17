#!/bin/sh
# Builds a release Cairn.app into build/ instead of installing it.
CAIRN_APP_DIR="$(cd "$(dirname "$0")" && pwd)/build" exec "$(dirname "$0")/build.sh"
