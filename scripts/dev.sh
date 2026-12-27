#!/bin/zsh
# Development harness. Works ONLY on a copy of Dia inside build/, launched with
# its own empty home folder and a mock keychain. It never touches
# /Applications/Dia.app or the real Dia profile.
#
#   scripts/dev.sh build      clone Dia, compile the add-on (with dev inspector), sign
#   scripts/dev.sh run        launch the copy (visible window), isolated
#   scripts/dev.sh stop       stop the copy
#   scripts/dev.sh cmd "..."  send inspector commands, wait for them to finish
set -euo pipefail
ROOT=${0:A:h:h}
BUILD=$ROOT/build
APP=$BUILD/Dia.app
HOME_DIR=$BUILD/home
DEV_DIR=$BUILD/dev
SOURCE_APP=/Applications/Dia.app
VENDOR_REQ='=anchor apple generic and identifier "company.thebrowser.dia" and certificate leaf[subject.OU] = "S6N382Y83G"'
ADDON=Contents/Frameworks/ArcLook.dylib

build() {
  mkdir -p $BUILD
  codesign --verify --deep --strict -R "$VENDOR_REQ" $SOURCE_APP || { echo "source Dia is not the genuine vendor build; refusing"; exit 1; }
  clang -Wall -Wextra -O2 -o $BUILD/add_load_command $ROOT/src/patcher/add_load_command.c
  rm -rf $APP; cp -Rc $SOURCE_APP $APP
  local sources=($ROOT/src/addon/*.m(N) $ROOT/src/addon/core/*.m(N) $ROOT/tweaks/*/*.m(N) $ROOT/src/addon/dev/*.m)
  clang -dynamiclib -fobjc-arc -O1 -g -arch arm64 -mmacosx-version-min=14.0 -Wall \
    -I$ROOT/src/addon/core -framework AppKit -framework QuartzCore \
    -install_name @executable_path/../Frameworks/ArcLook.dylib -o $APP/$ADDON $sources
  codesign -f -s - -i dev.arclook.addon --timestamp=none $APP/$ADDON 2>/dev/null
  local cdhash=$(codesign -dvvv $APP/$ADDON 2>&1 | awk -F= '/^CDHash=/{print $2}')
  local b64=$(echo $cdhash | xxd -r -p | base64)
  cat > $BUILD/lc.plist <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>\$or</key><dict><key>validation-category</key><integer>1</integer><key>team-identifier</key><string>S6N382Y83G</string><key>cdhash</key><data>$b64</data></dict></dict></plist>
P
  cat > $BUILD/ent.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/><key>com.apple.security.device.audio-input</key><true/><key>com.apple.security.device.camera</key><true/><key>com.apple.security.personal-information.location</key><true/></dict></plist>
P
  $BUILD/add_load_command $APP/Contents/MacOS/Dia @executable_path/../Frameworks/ArcLook.dylib
  codesign -f -s - -o runtime --timestamp=none --entitlements $BUILD/ent.plist --library-constraint $BUILD/lc.plist $APP 2>/dev/null
  codesign --verify --strict $APP
  echo "built $APP (add-on cdhash $cdhash)"
}

running() { pgrep -f "$APP/Contents/MacOS/Dia" >/dev/null; }

stop() {
  pkill -f "$APP/Contents/" 2>/dev/null || true
  for i in {1..20}; do running || return 0; sleep 0.25; done
  pkill -9 -f "$APP/Contents/" 2>/dev/null || true
}

run() {
  running && { echo "already running"; return 0; }
  mkdir -p $HOME_DIR $DEV_DIR; rm -f $DEV_DIR/cmd $DEV_DIR/ack $DEV_DIR/probe.log
  # Launched directly, never through `open`: `open` did not pass the
  # environment through, which would point the copy at the real home folder.
  CFFIXED_USER_HOME=$HOME_DIR ARCLOOK_DEV_DIR=$DEV_DIR ARCLOOK_PROBE_LOG=$DEV_DIR/probe.log \
    $APP/Contents/MacOS/Dia --use-mock-keychain --user-data-dir=$HOME_DIR/udd "$@" \
    >$DEV_DIR/stdout.log 2>$DEV_DIR/stderr.log &!
  for i in {1..40}; do [[ -s $DEV_DIR/probe.log ]] && break; sleep 0.25; done
  # Isolation check: the add-on must have seen our environment.
  [[ -s $DEV_DIR/probe.log ]] || { echo "isolation check failed: add-on did not see the dev environment; stopping"; stop; exit 1; }
  echo "running, isolated in $HOME_DIR"
}

cmd() {
  running || { echo "not running"; exit 1; }
  local before=$(cat $DEV_DIR/ack 2>/dev/null || echo 0)
  print -r -- "$1" > $DEV_DIR/cmd.tmp; mv $DEV_DIR/cmd.tmp $DEV_DIR/cmd
  for i in {1..40}; do [[ $(cat $DEV_DIR/ack 2>/dev/null || echo 0) != $before ]] && return 0; sleep 0.25; done
  echo "inspector did not answer"; exit 1
}

case ${1:-} in
  build) build ;;
  run) shift; run "$@" ;;
  stop) stop ;;
  cmd) cmd "$2" ;;
  *) echo "usage: dev.sh build|run|stop|cmd \"...\""; exit 2 ;;
esac
