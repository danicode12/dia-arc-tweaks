#!/bin/zsh
# Development harness. Works ONLY on a copy of Dia inside build/dev, launched
# with its own home folder and a mock keychain. It never touches
# /Applications/Dia.app or the real Dia profile.
#
#   scripts/dev.sh build            patch the dev copy (add-on plus dev inspector)
#   scripts/dev.sh run [tweaks]     open the dev copy; tweaks is a comma list or "all"
#   scripts/dev.sh stop             close the dev copy
#   scripts/dev.sh cmd "<command>"  send an inspector command and wait for it
#                                   (dump, snap, action <selector>, classes <text>, methods <class>)
#
# The dev copy keeps its own profile in build/dev/home between runs, so a
# sign-in done once in the dev copy lasts.
emulate -L zsh
set -euo pipefail
ROOT=${0:A:h:h}
DEV=$ROOT/build/dev
GENUINE=/Applications/Dia.app
export ARCLOOK_APP=$DEV/Applications/Dia.app ARCLOOK_HOME=$DEV/support ARCLOOK_DOMAIN=dev.arclook.dev
export ARCLOOK_NO_LSREGISTER=1 ARCLOOK_DEV=1
HOME_DIR=$DEV/home
IO=$DEV/io

running() { pgrep -f "^$ARCLOOK_APP/Contents/MacOS/Dia" >/dev/null; }

stop() {
  pkill -f "^$ARCLOOK_APP/Contents/" 2>/dev/null || true
  local i; for i in {1..20}; do running || return 0; sleep 0.25; done
  pkill -9 -f "^$ARCLOOK_APP/Contents/" 2>/dev/null || true
}

build() {
  running && stop
  mkdir -p $DEV/Applications
  # Start from the genuine app whenever the dev copy is missing or out of date.
  if [[ ! -d $ARCLOOK_APP || $(plutil -extract CFBundleVersion raw $ARCLOOK_APP/Contents/Info.plist) != $(plutil -extract CFBundleVersion raw $GENUINE/Contents/Info.plist) ]]; then
    rm -rf "${ARCLOOK_APP:?}"
    cp -Rc $GENUINE $ARCLOOK_APP
  fi
  $ROOT/bin/arclook apply
}

run() {
  running && { print "already running"; return 0; }
  [[ -f $ARCLOOK_APP/Contents/Frameworks/ArcLook.dylib ]] || { print "build first: scripts/dev.sh build"; exit 1; }
  mkdir -p $HOME_DIR $IO
  rm -f $IO/cmd $IO/ack $IO/probe.log
  # Launched directly, never through `open`: `open` does not reliably pass the
  # environment, and without it the copy would use the real home folder.
  CFFIXED_USER_HOME=$HOME_DIR ARCLOOK_DEV_PROBE_LOAD=${ARCLOOK_DEV_PROBE_LOAD:-} ARCLOOK_DEV_DIR=$IO ARCLOOK_PROBE_LOG=$IO/probe.log ARCLOOK_TWEAKS=${1:-none} \
    $ARCLOOK_APP/Contents/MacOS/Dia --use-mock-keychain --user-data-dir=$HOME_DIR/udd \
    >$IO/stdout.log 2>$IO/stderr.log &!
  local i; for i in {1..40}; do [[ -s $IO/probe.log ]] && break; sleep 0.25; done
  # Isolation check: the add-on must have seen our environment.
  [[ -s $IO/probe.log ]] || { print "isolation check failed: the add-on did not see the dev environment; stopping"; stop; exit 1; }
  print "running, isolated in $HOME_DIR"
}

cmd() {
  running || { print "not running"; exit 1; }
  local before=$(cat $IO/ack 2>/dev/null || print 0)
  print -r -- "$1" > $IO/cmd.tmp; mv $IO/cmd.tmp $IO/cmd
  local i; for i in {1..40}; do [[ $(cat $IO/ack 2>/dev/null || print 0) != $before ]] && return 0; sleep 0.25; done
  print "inspector did not answer"; exit 1
}

case ${1:-} in
  build) build ;;
  run) run ${2:-} ;;
  stop) stop ;;
  cmd) cmd "$2" ;;
  *) sed -n '2,13p' $0 | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
