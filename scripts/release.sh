#!/bin/bash
# Builds, signs, notarizes and publishes one release. Run through `make release`.
#
#   VERSION        x.y.z (required)
#   NOTES          markdown release notes (optional)
#   PUBLISH=0      stop after preparing dist/release, upload nothing
#   SIGN_IDENTITY  defaults to the only "Developer ID Application" identity
#   NOTARY_PROFILE notarytool keychain profile (default: macpulse)
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "release: $*" >&2; exit 1; }

VERSION="${VERSION:?}"
RELEASE_REPO="${RELEASE_REPO:-dangthuyenvuong/macpulse-releases}"
KEY_ACCOUNT="${KEY_ACCOUNT:-macpulse}"
NOTARY_PROFILE="${NOTARY_PROFILE:-macpulse}"
PUBLISH="${PUBLISH:-1}"
OUT=dist/release
APP="$OUT/MacPulse.app"
STAGE="$OUT/upload"
ZIP="MacPulse-$VERSION.zip"
TAG="v$VERSION"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION must be x.y.z, got '$VERSION'"
[[ -s Support/update-public-key.txt ]] || fail "no update key; run: make update-key"
[[ -z "${NOTES:-}" || -f "$NOTES" ]] || fail "release notes not found: $NOTES"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning |
        sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p')
    [[ -n "$SIGN_IDENTITY" ]] || fail "no 'Developer ID Application' certificate (see docs/releasing.md)"
    [[ $(wc -l <<<"$SIGN_IDENTITY") -eq 1 ]] || fail "several Developer ID identities; set SIGN_IDENTITY"
fi

if [[ "$PUBLISH" == 1 ]]; then
    [[ "$SIGN_IDENTITY" != - ]] || fail "will not publish an ad-hoc signed build"
    gh repo view "$RELEASE_REPO" >/dev/null || fail "cannot read $RELEASE_REPO"
    ! gh release view "$TAG" --repo "$RELEASE_REPO" >/dev/null 2>&1 || fail "$TAG is already published"
    # Publishing an older version as "latest" would hide newer ones from everyone.
    LATEST=$(gh release view --repo "$RELEASE_REPO" --json tagName --jq .tagName 2>/dev/null || true)
    if [[ -n "$LATEST" ]]; then
        [[ $(printf '%s\n%s\n' "${LATEST#v}" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1) == "$VERSION" ]] ||
            fail "$VERSION is older than the published $LATEST"
    fi
fi

make bundle CONFIG=release VERSION="$VERSION" APP_DIR="$OUT" UPDATES=1 \
    SIGN_IDENTITY="$SIGN_IDENTITY" RELEASE_REPO="$RELEASE_REPO"

rm -rf "$STAGE"
mkdir -p "$STAGE"
if [[ "$SIGN_IDENTITY" != - ]]; then
    ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
    xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait |
        tee "$OUT/notary.log"
    grep -q "status: Accepted" "$OUT/notary.log" || fail "notarization was not accepted"
    xcrun stapler staple "$APP"
    rm "$OUT/notarize.zip"
fi
ditto -c -k --sequesterRsrc --keepParent "$APP" "$STAGE/$ZIP"
[[ -z "${NOTES:-}" ]] || cp "$NOTES" "$STAGE/MacPulse-$VERSION.md"

# Installs older than x.y.0 are asked first; patch releases install on their own.
FLOOR="${VERSION%.*}.0"
.build/artifacts/sparkle/Sparkle/bin/generate_appcast \
    --account "$KEY_ACCOUNT" \
    ${ED_KEY_FILE:+--ed-key-file "$ED_KEY_FILE"} \
    --download-url-prefix "https://github.com/$RELEASE_REPO/releases/download/$TAG/" \
    --major-version "$FLOOR" \
    --maximum-deltas 0 \
    --embed-release-notes \
    "$STAGE"
grep -q 'sparkle:edSignature' "$STAGE/appcast.xml" || fail "the appcast has no signature"

if [[ "$PUBLISH" != 1 ]]; then
    echo "Prepared $STAGE (nothing uploaded)."
    exit 0
fi

if [[ -n "${NOTES:-}" ]]; then NOTE_ARGS=(--notes-file "$NOTES"); else NOTE_ARGS=(--notes "MacPulse $VERSION"); fi
gh release create "$TAG" "$STAGE/$ZIP" "$STAGE/appcast.xml" \
    --repo "$RELEASE_REPO" --title "MacPulse $VERSION" --latest "${NOTE_ARGS[@]}"
echo "Published $TAG to https://github.com/$RELEASE_REPO/releases/tag/$TAG"
