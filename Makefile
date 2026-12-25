APP_NAME := MacPulse

# Settings of this machine, not committed. Set DEV_IDENTITY there to sign
# development builds with your own certificate: the keychain and Accessibility
# permissions you grant then survive rebuilds, which ad-hoc signing loses.
-include local.mk

# Release settings. A plain `make run` builds a debug app with no update feed, so
# a development copy never replaces itself with a published release.
CONFIG ?= debug
VERSION ?= $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)
APP_DIR ?= dist
RELEASE_REPO ?= dangthuyenvuong/macpulse-releases
FEED_URL ?= https://github.com/$(RELEASE_REPO)/releases/latest/download/appcast.xml
UPDATE_PUBLIC_KEY ?= $(shell cat Support/update-public-key.txt 2>/dev/null)
# "-" is ad-hoc. A release needs a "Developer ID Application: …" identity.
SIGN_IDENTITY ?= -
# Set to 1 to include the update feed and public key.
UPDATES ?= 0
# Keychain account that holds the private update key.
KEY_ACCOUNT ?= macpulse

SWIFT_FLAGS := -c $(CONFIG)
ifeq ($(CONFIG),release)
SWIFT_FLAGS += --arch arm64 --arch x86_64
endif

APP := $(APP_DIR)/$(APP_NAME).app
CONTENTS := $(APP)/Contents
SPARKLE := $(CONTENTS)/Frameworks/Sparkle.framework
SPARKLE_BIN := .build/artifacts/sparkle/Sparkle/bin
PLIST := /usr/libexec/PlistBuddy

# The hardened runtime (needed for notarization) only works with a real identity:
# an ad-hoc app under it cannot load its own frameworks.
DEV_IDENTITY ?=
ifeq ($(SIGN_IDENTITY),-)
SIGN := codesign --force --sign "$(if $(DEV_IDENTITY),$(DEV_IDENTITY),-)" --timestamp=none
SIGN_APP := $(SIGN)
else
SIGN := codesign --force --sign "$(SIGN_IDENTITY)" --options runtime --timestamp
SIGN_APP := $(SIGN) --entitlements Support/MacPulse.entitlements
endif

.PHONY: build test bundle run logs clean update-key release

build:
	swift build $(SWIFT_FLAGS)

test:
	swift test

bundle: build
	rm -rf "$(APP)"
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources" "$(CONTENTS)/Frameworks" "$(CONTENTS)/Helpers"
	BIN="$$(swift build $(SWIFT_FLAGS) --show-bin-path)" && \
		cp "$$BIN/$(APP_NAME)" "$(CONTENTS)/MacOS/$(APP_NAME)" && \
		cp "$$BIN/$(APP_NAME)TerminalHost" "$(CONTENTS)/Helpers/" && \
		ditto "$$BIN/Sparkle.framework" "$(SPARKLE)"
	# Only sandboxed apps use Sparkle's XPC services.
	rm -rf "$(SPARKLE)/XPCServices" "$(SPARKLE)/Versions/B/XPCServices"
	cp Support/Info.plist "$(CONTENTS)/Info.plist"
	cp Support/AppIcon.icns "$(CONTENTS)/Resources/"
	$(PLIST) -c 'Set :CFBundleShortVersionString $(VERSION)' -c 'Set :CFBundleVersion $(VERSION)' "$(CONTENTS)/Info.plist"
ifeq ($(UPDATES),1)
	@test -n "$(UPDATE_PUBLIC_KEY)" || { echo "No update key. Run: make update-key"; exit 1; }
	$(PLIST) -c 'Add :SUFeedURL string $(FEED_URL)' -c 'Add :SUPublicEDKey string $(UPDATE_PUBLIC_KEY)' "$(CONTENTS)/Info.plist"
endif
	printf 'APPL????' > "$(CONTENTS)/PkgInfo"
	$(SIGN) "$(SPARKLE)/Versions/B/Autoupdate"
	$(SIGN) "$(SPARKLE)/Versions/B/Updater.app"
	$(SIGN) "$(SPARKLE)"
	$(SIGN_APP) "$(CONTENTS)/Helpers/$(APP_NAME)TerminalHost"
	$(SIGN_APP) "$(APP)"
	@echo "Built $(APP) $(VERSION)"

run: bundle
	-pkill -x "$(APP_NAME)" 2>/dev/null
	@# The old copy saves its state before it exits, and opening while it is
	@# still quitting fails with error -609. Wait up to 10 seconds for it.
	@for i in $$(seq 100); do pgrep -x "$(APP_NAME)" >/dev/null || break; sleep 0.1; done
	@! pgrep -x "$(APP_NAME)" >/dev/null || { echo "$(APP_NAME) is still running; quit it, then: open $(APP)"; exit 1; }
	open "$(APP)"

logs: bundle
	"$(CONTENTS)/MacOS/$(APP_NAME)"

# Creates the private update key in the login keychain (kept if it already exists)
# and records the public half, which every release embeds.
update-key: build
	$(SPARKLE_BIN)/generate_keys --account $(KEY_ACCOUNT)
	$(SPARKLE_BIN)/generate_keys --account $(KEY_ACCOUNT) -p > Support/update-public-key.txt

# make release VERSION=0.2.0 NOTES=notes.md   (see docs/releasing.md)
release:
	VERSION="$(VERSION)" NOTES="$(NOTES)" RELEASE_REPO="$(RELEASE_REPO)" KEY_ACCOUNT="$(KEY_ACCOUNT)" scripts/release.sh

clean:
	swift package clean
	rm -rf .build dist
