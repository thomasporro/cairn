# Keeps the app, build products and screenshots of this checkout inside it, so that worktrees do not
# test each other's app and ~/Applications/Cairn.app stays as it is. Source it from the checkout's top folder:
#   . tools/isolated-env.sh && ./build.sh && tools/e2e-test.sh
export CAIRN_APP_DIR="$PWD/build"
export CAIRN_SCRATCH="$PWD/.build/app"
export CAIRN_SHOTS="$PWD/build/shots"
export CAIRN_APP_BIN="$CAIRN_APP_DIR/Cairn.app/Contents/MacOS/Cairn"
