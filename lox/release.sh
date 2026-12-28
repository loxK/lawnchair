#!/usr/bin/env bash
# Build, sign and publish a release of Lawnchair Lox, then update fdroid.knc.nc.
#
#   lox/release.sh --dry-run            build and check the APK, publish nothing
#   lox/release.sh "Tag message"        publish today's version
#   VERSION=2026.12.28.1 lox/release.sh "Tag message"   second release of a day
set -euo pipefail
cd "$(dirname "$0")/.."

repo=loxK/lawnchair
app=nc.lox.lawnchair
signer=4dfdfccad4c2f6c5fa7390bbea47d63d882ffcbd3894286eb2e9d0d2b727bea8
index=https://fdroid.knc.nc/fdroid/repo/index-v2.json
export ANDROID_HOME="${ANDROID_HOME:-$HOME/.local/share/android-sdk}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}"

fail() { echo "$*" >&2; exit 1; }

message="${1:-}"
[[ -n "$message" ]] || fail "Usage: $0 --dry-run | \"Tag message\""
version="${VERSION:-$(date +%Y.%m.%d)}"
[[ "$version" =~ ^20[0-9]{2}\.[0-9]{2}\.[0-9]{2}(\.[1-9][0-9]?)?$ ]] || fail "Bad version: $version"
tag="v$version"

[[ "$(git branch --show-current)" == lox ]] || fail "Releases are made from the lox branch"
[[ -s keystore.properties ]] || fail "keystore.properties is missing: the APK would have the debug signature"
if [[ "$message" != --dry-run ]]; then
  [[ -z "$(git status --porcelain)" ]] || fail "Commit the changes first"
  [[ -z "$(git ls-remote origin "refs/tags/$tag")" ]] || fail "$tag already exists: set VERSION=$version.1"
fi

out=build/outputs/apk/lawnWithQuickstepGithub/release
rm -f "$out"/*.apk
./gradlew assembleLawnWithQuickstepGithubRelease "-PloxVersion=$version" --console=plain
apk=("$out"/*.apk)

tools=$(printf '%s\n' "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
badging=$("$tools/aapt2" dump badging "${apk[0]}")
code=$(sed -n "s/^package: name='$app' versionCode='\([0-9]*\)'.*/\1/p" <<<"$badging")
[[ -n "$code" ]] || fail "The APK is not $app"
"$tools/apksigner" verify --print-certs "${apk[0]}" 2>/dev/null | grep -q "SHA-256 digest: $signer" ||
  fail "The APK is not signed with the Lawnchair Lox key"
online=$(curl --fail --silent --show-error --max-time 30 "$index" |
  jq --arg app "$app" '[.packages[$app].versions[]?.manifest.versionCode] | max // 0')
((code > online)) || fail "versionCode $code is not higher than $online, already published"
echo "$tag, versionCode $code (online: $online): ${apk[0]}"

[[ "$message" == --dry-run ]] && exit

asset="build/lawnchair-lox.apk"
cp "${apk[0]}" "$asset"
# Upstream squash merges are committed by GitHub, the changes of this branch are not.
upstream="LawnchairLauncher/lawnchair@$(git log -1 --committer=noreply@github.com --format=%H)"
git tag -a "$tag" -m "$message"
# The branch is rebased on each upstream update, the tags keep every released version.
git push --force-with-lease origin lox "$tag"
gh release create "$tag" "$asset" --repo "$repo" --verify-tag --title "$message" --notes "Based on $upstream."
glab api --hostname code.gaiac.io --method POST "projects/259/pipeline?ref=main" | jq -r '"F-Droid: " + .web_url'
