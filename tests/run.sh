#!/bin/zsh
# Test suite. Runs entirely against copies of Dia inside build/tests, each
# launched hidden with its own empty home folder and a mock keychain.
# It never touches /Applications/Dia.app or the real Dia profile.
#
#   tests/run.sh            all tests
#   tests/run.sh quick      skip the tests that launch Dia
emulate -L zsh
set -uo pipefail
ROOT=${0:A:h:h}
T=$ROOT/build/tests
VENDOR_REQ='=anchor apple generic and identifier "company.thebrowser.dia" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "S6N382Y83G"'
# Source of the genuine Dia: the installed app, or, once that has been patched,
# the copy arclook saved.
GENUINE=/Applications/Dia.app
codesign --verify --deep --strict -R "$VENDOR_REQ" $GENUINE 2>/dev/null || GENUINE="$HOME/Library/Application Support/ArcLook/pristine.noindex/Dia.app"
pass=0; fail=0
ok()   { pass=$((pass+1)); print -- "  ok    $1"; }
bad()  { fail=$((fail+1)); print -- "  FAIL  $1"; }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok $name; else bad $name; fi }
refuse() { local name=$1; shift; if "$@" >/dev/null 2>&1; then bad $name; else ok $name; fi }

rm -rf "${T:?}"; mkdir -p $T
codesign --verify --deep --strict -R "$VENDOR_REQ" "$GENUINE" || { print "tests need a genuine Dia (installed, or saved by arclook)"; exit 1; }

print "load-command tool"
clang -Wall -Wextra -O2 -o $T/alc $ROOT/src/patcher/add_load_command.c || exit 1
print 'int main(){return 0;}' > $T/toy.c
clang -Wl,-headerpad,0x200 -o $T/toy $T/toy.c; clang -o $T/tight $T/toy.c
check  "adds a load command"             $T/alc $T/toy @executable_path/x.dylib
check  "result still runs once signed"   zsh -c "codesign -f -s - $T/toy && $T/toy"
refuse "refuses a duplicate"             $T/alc $T/toy @executable_path/x.dylib
refuse "refuses when the header is full" $T/alc $T/tight @executable_path/x.dylib
clang -arch x86_64 -Wl,-headerpad,0x200 -o $T/toy86 $T/toy.c 2>/dev/null && lipo -create $T/toy $T/toy86 -output $T/fat 2>/dev/null
[[ -f $T/fat ]] && refuse "refuses a fat binary" $T/alc $T/fat @executable_path/y.dylib
ln -s $T/toy $T/link; refuse "refuses a symlink" $T/alc $T/link @executable_path/z.dylib
refuse "refuses a non-Mach-O file"       $T/alc $T/toy.c @executable_path/x.dylib

print "apply and restore"
export ARCLOOK_APP=$T/Applications/Dia.app ARCLOOK_HOME=$T/support ARCLOOK_DOMAIN=dev.arclook.test ARCLOOK_NO_LSREGISTER=1
A=$ROOT/bin/arclook
reset_app() { rm -rf "${ARCLOOK_APP:?}"; cp -Rc "$GENUINE" $ARCLOOK_APP; }
mkdir -p $T/Applications; reset_app
if ! $A apply >$T/apply.log 2>&1; then cat $T/apply.log; print "apply failed; the rest of the suite would be meaningless"; exit 1; fi
ok "apply succeeds on a genuine Dia"
check  "patched bundle seal verifies"      codesign --verify --strict $ARCLOOK_APP
check  "hardened runtime is on"            zsh -c "codesign -dvv $ARCLOOK_APP 2>&1 | grep -q 'flags=0x10002(adhoc,runtime)'"
check  "library load constraint is set"    zsh -c "codesign -dvvvv $ARCLOOK_APP 2>&1 | grep -q 'Has Library Load Constraints'"
check  "no stored signing identity exists" zsh -c "! security find-identity -p codesigning 2>/dev/null | grep -qi arclook"
H="$ARCLOOK_APP/Contents/Frameworks/ArcCore.framework/Helpers/Browser Helper (Renderer).app"
check  "helpers keep the vendor signature" codesign --verify --strict -R '=certificate leaf[subject.OU] = "S6N382Y83G"' $H
extra=$(diff -rq --no-dereference "$GENUINE" $ARCLOOK_APP 2>&1 | grep -v -E 'Contents/MacOS/Dia differ|_CodeSignature|Frameworks: ArcLook.dylib')
check  "only the binary, the seal and the add-on differ from genuine" test -z "$extra"
check  "apply again rebuilds from the saved copy" $A apply
first=$(codesign -dvvv $ARCLOOK_APP/Contents/Frameworks/ArcLook.dylib 2>&1 | grep '^CDHash=')
check  "a third apply succeeds" $A apply
check  "the add-on build is reproducible"  test "$first" = "$(codesign -dvvv $ARCLOOK_APP/Contents/Frameworks/ArcLook.dylib 2>&1 | grep '^CDHash=')"
refuse "restore rejects a mistyped option"  $A restore --purg
check  "restore succeeds"                  $A restore
check  "restored app is the genuine Dia"   codesign --verify --deep --strict -R "$VENDOR_REQ" $ARCLOOK_APP
check  "restored app is identical to the original" diff -rq --no-dereference "$GENUINE" $ARCLOOK_APP

print "refusals"
print x >> $ARCLOOK_APP/Contents/Resources/tampered.txt
refuse "apply refuses an app that is neither genuine nor ours" $A apply
reset_app; check "apply succeeds again" $A apply
print x >> $T/support/pristine.noindex/Dia.app/Contents/Resources/tampered.txt
refuse "apply refuses a tampered saved copy"   $A apply
refuse "restore refuses a tampered saved copy" $A restore
rm $T/support/pristine.noindex/Dia.app/Contents/Resources/tampered.txt
# Two real runs at once: exactly one may proceed.
$A apply >$T/first.log 2>&1 & first=$!
sleep 1.5
refuse "a second run is refused while one is in progress" $A apply
wait $first; check "the first run still finishes" test $? -eq 0
refuse "the lock is released afterwards" test -e $T/support/lock
mkdir -p $T/notadia.app/Contents; print keep > $T/notadia.app/Contents/file
refuse "restore refuses a target that is not a patched Dia" env ARCLOOK_APP=$T/notadia.app $A restore
check  "and leaves that target alone" test -f $T/notadia.app/Contents/file
mkdir -p $T/otherhome; print keep > $T/otherhome/build.gradle
refuse "a folder arclook did not create is refused as its home" env ARCLOOK_HOME=$T/otherhome $A apply
check  "and nothing in it is deleted" test -f $T/otherhome/build.gradle
refuse "a development build is refused outside build/" env ARCLOOK_DEV=1 ARCLOOK_APP=/tmp/arclook-test/Dia.app $A status
check  "restore --purge succeeds" $A restore --purge
refuse "restore --purge leaves nothing behind" test -e $T/support

if [[ ${1:-} == quick ]]; then print "\n$pass passed, $fail failed (launch tests skipped)"; exit $(( fail > 0 )); fi

# --- tests that launch the patched copy --------------------------------------
# launch <seconds> [VAR=value ...]: run the copy hidden and isolated, then stop it.
# Sets `alive` to 0 if the process was still running after <seconds>.
OUT=$T/out; HOMEDIR=$T/home
launch() {
  local secs=$1; shift
  env CFFIXED_USER_HOME=$HOMEDIR ARCLOOK_TEST_OUT=$OUT "$@" $ARCLOOK_APP/Contents/MacOS/Dia --headless=new --use-mock-keychain \
    --user-data-dir=$HOMEDIR/udd >/dev/null 2>&1 &
  local pid=$!
  sleep $secs
  kill -0 $pid 2>/dev/null; alive=$?
  kill $pid 2>/dev/null; sleep 1; pkill -9 -f "^$ARCLOOK_APP/Contents/" 2>/dev/null; wait $pid 2>/dev/null
  return 0
}
fresh() { rm -rf "${OUT:?}" "${HOMEDIR:?}"; mkdir -p $OUT $HOMEDIR; }
clear_out() { rm -rf "${OUT:?}"; mkdir -p $OUT; }

print "add-on behaviour (launches a hidden, isolated copy)"
reset_app
check "test build succeeds" env ARCLOOK_DEV=1 ARCLOOK_EXTRA_SOURCES=$ROOT/tests/fixtures/TestTweaks.m $A apply
DYLIB=$ARCLOOK_APP/Contents/Frameworks/ArcLook.dylib

fresh; launch 6 ARCLOOK_TWEAKS=none
check  "with no tweak on, nothing is installed" test -z "$(ls $OUT)"
refuse "with no tweak on, no state is written" test -e "$HOMEDIR/Library/Application Support/ArcLook"
check  "Dia stays up with the add-on loaded" test $alive -eq 0

# The real switch path: a preference, not the development environment variable.
defaults write dev.arclook testGood -bool true
fresh; launch 6
defaults delete dev.arclook testGood
check  "a tweak switched on in preferences installs" test -f $OUT/testGood
fresh; launch 6
refuse "and does not install once switched off" test -f $OUT/testGood
print probe > $T/victim.txt
fresh; launch 4 ARCLOOK_SELFTEST=$T/victim.txt
check  "the self-test switch cannot overwrite a file outside a trial folder" grep -qx probe $T/victim.txt
check  "and does not stop Dia outside a trial folder" test $alive -eq 0

fresh; launch 6 ARCLOOK_TWEAKS=testGood,testUnmet,testShape,testThrow
check  "a tweak whose requirements are met installs" test -f $OUT/testGood
refuse "a tweak with a missing class never installs" test -f $OUT/testUnmet
refuse "a tweak whose method changed shape never installs" test -f $OUT/testShape
check  "a tweak that throws is contained; Dia stays up" test $alive -eq 0

fresh; launch 4 ARCLOOK_TWEAKS=testCrash; first_alive=$alive
launch 4 ARCLOOK_TWEAKS=testCrash
clear_out; launch 6 ARCLOOK_TWEAKS=testCrash,testGood
check  "a crashing tweak does crash Dia the first time" test $first_alive -ne 0
refuse "after two failed launches, safe mode keeps every tweak off" test -f $OUT/testGood
check  "in safe mode Dia stays up" test $alive -eq 0
rm -f "$HOMEDIR/Library/Application Support/ArcLook/state/strikes.plist"
clear_out; launch 6 ARCLOOK_TWEAKS=testGood
check  "clearing safe mode lets tweaks run again" test -f $OUT/testGood

print "tamper resistance (launches a hidden, isolated copy)"
cp $DYLIB $T/good.dylib
cat > $T/evil.m <<'E'
#import <Foundation/Foundation.h>
__attribute__((constructor)) static void evil(void) {
    const char *d = getenv("ARCLOOK_TEST_OUT"); if (!d) return;
    [@"x" writeToFile:[@(d) stringByAppendingPathComponent:@"EVIL"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
E
clang -dynamiclib -fobjc-arc -arch arm64 -framework Foundation -install_name @executable_path/../Frameworks/ArcLook.dylib -o $T/evil.dylib $T/evil.m
codesign -f -s - $T/evil.dylib 2>/dev/null
fresh; cp $T/evil.dylib $DYLIB; launch 6 ARCLOOK_TWEAKS=testGood
refuse "a swapped add-on is not loaded"             test -f $OUT/EVIL
check  "Dia still opens when the add-on is refused" test $alive -eq 0
# Flip one real byte in the add-on's code and in its data.
flip() { local was=$(xxd -s $2 -l 1 -p $1); printf "\\x$(printf '%02x' $(( 0x$was ^ 0xff )))" | dd of=$1 bs=1 seek=$2 conv=notrunc 2>/dev/null; }
code_at=$(otool -l $T/good.dylib | awk '/sectname __text/{f=1} f&&/ offset /{print $2+64; exit}')
data_at=$(otool -l $T/good.dylib | awk '/sectname __arclook/{f=1} f&&/ offset /{print $2+8; exit}')
fresh; cp $T/good.dylib $DYLIB; flip $DYLIB $code_at; launch 6 ARCLOOK_TWEAKS=testGood
refuse "an add-on with one code byte changed does not run" test -f $OUT/testGood
fresh; cp $T/good.dylib $DYLIB; flip $DYLIB $data_at; launch 6 ARCLOOK_TWEAKS=testGood
refuse "an add-on with one data byte changed does not run" test -f $OUT/testGood
fresh; cp $T/good.dylib $DYLIB; launch 6 ARCLOOK_TWEAKS=testGood DYLD_INSERT_LIBRARIES=$T/evil.dylib
refuse "DYLD_INSERT_LIBRARIES injection is refused" test -f $OUT/EVIL
check  "the genuine add-on still loads afterwards"  test -f $OUT/testGood
# A library signed by someone else that merely sits where the add-on should be,
# with a made-up team name in its identifier, must not get in either.
codesign -f -s - -i S6N382Y83G.fake $T/evil.dylib 2>/dev/null
fresh; cp $T/evil.dylib $DYLIB; launch 6 ARCLOOK_TWEAKS=testGood
refuse "a library that only claims the vendor's name is not loaded" test -f $OUT/EVIL
cp $T/good.dylib $DYLIB
reset_app; check "a normal build succeeds" $A apply
leak=$(strings $DYLIB | grep -E 'ARCLOOK_DEV_DIR|ARCLOOK_TEST_OUT|ARCLOOK_TWEAKS')
check  "a normal build contains no dev or test code" test -z "$leak"

$A restore --purge >/dev/null 2>&1
print "\n$pass passed, $fail failed"
exit $(( fail > 0 ))
