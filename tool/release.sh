#!/usr/bin/env bash
# Freezes a release: tests, builds stamped APKs, tags the commit (GitHub Action tags it too).
#
#   tool/release.sh            # lite edition (default)
#   tool/release.sh lite full  # both editions
#
# Before running: bump "version:" in pubspec.yaml, add a CHANGELOG.md entry, commit.
# A version can be released only once - the tag v<version> must not exist yet.
set -euo pipefail
cd "$(dirname "$0")/.."

editions=("${@:-lite}")
version=$(sed -n 's/^version: *\([0-9.]*\)+\([0-9]*\).*/\1/p' pubspec.yaml)
build=$(sed -n 's/^version: *[0-9.]*+\([0-9]*\).*/\1/p' pubspec.yaml)
tag="v$version"

[[ -n "$version" ]] || { echo "No version in pubspec.yaml"; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Uncommitted changes - commit first."; exit 1; }
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git ls-remote --exit-code --tags origin "$tag" >/dev/null 2>&1; then
  echo "$tag already exists - bump the version in pubspec.yaml first."; exit 1
fi
grep -q "^## $version" CHANGELOG.md || { echo "Add a '## $version' section to CHANGELOG.md first."; exit 1; }

commit=$(git rev-parse --short HEAD)
date=$(date +%Y-%m-%d)
defines=(--dart-define=GIT_COMMIT="$commit" --dart-define=BUILD_DATE="$date" --dart-define=APP_VERSION="$version" --dart-define=APP_BUILD="$build")

echo "== Testing"
flutter test
flutter test --dart-define=LITE=true

mkdir -p dist
for ed in "${editions[@]}"; do
  echo "== Building $ed"
  extra=()
  [[ "$ed" == lite ]] && extra=(--dart-define=LITE=true)
  flutter build apk --release --flavor "$ed" "${extra[@]}" "${defines[@]}" \
    --split-per-abi --target-platform android-arm64
  cp "build/app/outputs/flutter-apk/app-arm64-v8a-$ed-release.apk" "dist/message-hub-$version-$ed-arm64.apk"
done

echo "== Tagging $tag ($commit)"
git tag -a "$tag" -m "Release $version (build $build)"
# The GitHub Action (.github/workflows/tag-release.yml) also creates the tag when the
# version bump reaches main, so a failed push here (e.g. a restricted environment) is fine.
git push origin "$tag" || echo "Tag not pushed - the 'Tag release' GitHub Action will create it."
ls -la dist/*"$version"*
