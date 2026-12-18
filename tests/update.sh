#!/usr/bin/env bash
# Hermetic: no systemd, Docker, SSH, ADB or Gradle services are invoked.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/oms-update-test.XXXXXXXX)
trap 'rm -r -- "$tmp"' EXIT
export OMS_TEST_IMAGE=oms-rust-tests:local HOME="$tmp" XDG_RUNTIME_DIR="$tmp"
dir="$tmp/.local/lib/oms-v3"
mkdir -p "$dir"
exe="$dir/sidekick-bridge"
staged="$dir/.sidekick-bridge.AbcD1234"
source scripts/lib/switch-service

# Override only the external service checks. Use the actual rename, checksum and rollback code.
healthy() { [[ "$scenario" != unhealthy ]]; }
restart_checked() {
  cat "$exe" >>"$tmp/restarts"
  [[ "$scenario" != broken && ( "$scenario" != rollback || $(cat "$exe") == old ) ]]
}
for scenario in success rollback broken stale corrupt unhealthy; do
  printf old >"$exe"
  chmod 700 "$exe"
  printf new >"$staged"
  : >"$tmp/restarts"
  old=$(sha256sum "$exe")
  new=$(sha256sum "$staged")
  case "$scenario" in
    stale) old=$new ;;
    corrupt) printf corrupted >"$staged" ;;
  esac
  # Do not call with "if" or "||": Bash would disable errexit inside the function.
  set +e
  (set -e; switch_service bridge "$staged" "${new%% *}" "${old%% *}")
  status=$?
  set -e
  [[ ! -e "$staged" ]]
  case "$scenario" in
    success)
      [[ $status == 0 && $(cat "$exe") == new && $(cat "$exe.previous") == old ]]
      [[ $(cat "$tmp/restarts") == new ]] ;;
    rollback|broken)
      [[ $(cat "$exe") == old && $(cat "$tmp/restarts") == newold ]]
      if [[ "$scenario" == rollback ]]; then [[ $status == 1 ]]; else [[ $status == 2 ]]; fi ;;
    *) [[ $status != 0 && $(cat "$exe") == old && ! -s "$tmp/restarts" ]] ;;
  esac
done
for options in 'android --focused --skip-tests' 'relay --bridge-delay 1' 'bridge --build-only --bridge-delay 5' 'android --previous-apk old'; do
  # shellcheck disable=SC2086
  if scripts/update $options > /dev/null 2>&1; then exit 1; else [[ $? == 2 ]]; fi
done

# Test orchestration in a fixture. Reject all unexpected host operations.
mkdir -p "$tmp"/{bin,scripts/lib,app/android/scripts,app/server/deploy}
cp scripts/update "$tmp/scripts/"
cat >"$tmp/bin/record" <<'SH'
#!/usr/bin/env bash
set -eu
name=${0##*/}
echo "$name${*:+ $*}" >>"$HOME/actions"
case "$name" in
  make|docker|check-boundaries|sync-proto.sh|test-release.sh|icons) ;;
  android-build)
    if [[ ${FAIL_ANDROID:-0} == 1 ]]; then exit 27; fi
    mkdir -p app/build/outputs/apk/debug
    touch app/build/outputs/apk/debug/app-debug.apk ;;
  *) exit 99 ;;
esac
SH
chmod +x "$tmp/bin/record"
for name in make docker ssh scp systemctl systemd-run adb; do ln -s record "$tmp/bin/$name"; done
for path in scripts/check-boundaries scripts/icons scripts/lib/android-build app/server/deploy/test-release.sh app/android/scripts/sync-proto.sh; do
  ln -s "$tmp/bin/record" "$tmp/$path"
done
export PATH="$tmp/bin:$PATH"
"$tmp/scripts/update" all --build-only --focused --offline >/dev/null
cat >"$tmp/expected" <<'END'
check-boundaries
sync-proto.sh --check
docker image inspect oms-rust-tests:local
make verify
make lab-build
make docker-test
make release-build
test-release.sh
icons --check
android-build debug focused 1
END
diff -u "$tmp/expected" "$tmp/actions"
: >"$tmp/actions"
if FAIL_ANDROID=1 "$tmp/scripts/update" all --focused --offline >/dev/null; then exit 1; else [[ $? == 27 ]]; fi
diff -u "$tmp/expected" "$tmp/actions"
echo "Update checks passed"
