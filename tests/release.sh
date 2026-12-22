#!/usr/bin/env bash
# No git remote or live GitHub access. Publish only after all six asset digests match.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d /tmp/sidekick-release-test.XXXXXXXX)
trap 'rm -r -- "$stage"' EXIT
export PATH="$stage:$PATH"
cat > "$stage/gh" <<'SH'
#!/usr/bin/env bash
set -eu
[[ "$1" == release ]]
case "$2" in
  view)
    if [[ "$*" == *"--json isDraft"* ]]; then
      [[ -e draft ]] || exit 1
      cat draft
    elif [[ "$*" == *"--json assets"* ]]; then
      python3 - <<'PY'
import hashlib,json,os,pathlib
assets = [{"name":p.name, "size":p.stat().st_size, "digest":"sha256:"+hashlib.sha256(p.read_bytes()).hexdigest()}
          for p in pathlib.Path(".").glob("*.apk*")]
if os.getenv("CORRUPT"): assets[-1]["digest"]="wrong"
print(json.dumps({"assets":assets}))
PY
    fi ;;
  create) [[ "$*" == *"--verify-tag"* && "$*" == *"--draft"* ]]; echo true > draft ;;
  upload) [[ $(cat draft) == true && "$*" == *"sidekick-engine.apk.sha256"* && "$*" == *"sidekick-video.apk.sha256"* ]] ;;
  edit) [[ "$*" == *"--draft=false"* ]]; echo false > draft ;;
  *) exit 2 ;;
esac
SH
chmod +x "$stage/gh"
(
  cd "$stage"
  for file in sidekick-v1.2.3-arm64-v8a-release.apk sidekick-engine.apk sidekick-video.apk; do
    echo "$file" > "$file"
    sha256sum "$file" > "$file.sha256"
  done
)
publish=(scripts/lib/publish-android v1.2.3 "$stage" example/example)
if CORRUPT=1 "${publish[@]}" >/dev/null 2>&1; then exit 1; fi
[[ $(cat "$stage/draft") == true ]]
"${publish[@]}" >/dev/null
[[ $(cat "$stage/draft") == false ]]
if "${publish[@]}" >/dev/null 2>&1; then exit 1; fi
echo "Release checks passed"

# Exercise the one-command entry point in isolation. Never call the real publisher.
mkdir -p "$stage/project/scripts"
cp scripts/pack "$stage/project/scripts/"
for entry in release update; do
  cat > "$stage/project/scripts/$entry" <<'SH'
#!/usr/bin/env bash
echo "$(basename "$0") $*"
SH
  chmod +x "$stage/project/scripts/$entry"
done
pack="$stage/project/scripts/pack"
[[ $("$pack") == "release android --publish --yes" ]]
[[ $("$pack" 1.2.3 --dry-run) == "release android 1.2.3" ]]
[[ $("$pack" --local --offline) == "update android --build-only --release --offline" ]]
if "$pack" bridge >/dev/null 2>&1; then exit 1; fi
if "$pack" --skip-tests >/dev/null 2>&1; then exit 1; fi
echo "Android pack entry checks passed"
