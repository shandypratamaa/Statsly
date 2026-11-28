# Build outputs live outside ~/Documents: files there can carry extended
# attributes (e.g. from iCloud sync) that make codesign fail.
DERIVED  := $(HOME)/Library/Developer/Xcode/DerivedData/Statsly-make
APP      := $(DERIVED)/Build/Products/Debug/Statsly.app
PKG_BUILD := /tmp/statslycore-build

.PHONY: build run test clean release appcast screenshots bump check-repo

build:
	xcodebuild -project Statsly.xcodeproj -scheme Statsly -configuration Debug \
		-destination 'platform=macOS' -derivedDataPath "$(DERIVED)" -quiet build

# Build, quit the old instance, relaunch.
run: build
	-pkill -x Statsly
	@# Give the old instance a moment to exit, or `open` fails with -600.
	@sleep 1
	open "$(APP)"

test:
	cd Packages/StatslyCore && swift test --scratch-path "$(PKG_BUILD)"

# ---------------------------------------------------------------------------
# Releases. Everything is built and signed on this Mac, because the
# Sparkle update key lives in your Keychain (account "statsly").
#
#   make bump V=1.1                set the version (and raise the build number)
#   make release REPO=you/Statsly  build dist/Statsly-<version>.dmg
#   make appcast REPO=you/Statsly  sign it for Sparkle and write dist/appcast.xml
#
# With a "Developer ID Application" certificate in your Keychain the app is signed with it and
# the disk image is notarized (credentials stored with notarytool store-credentials). Without one, the app
# is ad-hoc signed: it runs and updates, but people must click Open Anyway on first launch.
# ---------------------------------------------------------------------------
PBX := Statsly.xcodeproj/project.pbxproj
VERSION := $(shell awk -F' = ' '/MARKETING_VERSION/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
BUILD_NUMBER := $(shell awk -F' = ' '/CURRENT_PROJECT_VERSION/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
RELEASE_DERIVED := $(HOME)/Library/Developer/Xcode/DerivedData/Statsly-release
RELEASE_APP := $(RELEASE_DERIVED)/Build/Products/Release/Statsly.app
DMG := dist/Statsly-$(VERSION).dmg
REPO ?= $(shell awk -F' = ' '/STATSLY_GITHUB_REPO/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
DEVID := $(shell security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $$2; exit}')
NOTARY_PROFILE ?= statsly-notary
SPARKLE_BIN := $(DERIVED)/SourcePackages/artifacts/sparkle/Sparkle/bin

ifeq ($(DEVID),)
# Ad-hoc: no hardened runtime. Its library validation refuses ad-hoc signed frameworks
# (Sparkle), so the app would crash at launch. The hardened runtime is only needed for
# notarization, which the Developer ID path below does.
SIGN_FLAGS := CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO
else
SIGN_FLAGS := CODE_SIGN_IDENTITY="$(DEVID)" CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER= OTHER_CODE_SIGN_FLAGS=--timestamp
endif

check-repo:
	@echo "$(REPO)" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$$' && ! echo "$(REPO)" | grep -q '^OWNER/' \
		|| (echo "Pass your GitHub repository: make <target> REPO=yourname/Statsly"; exit 1)

# make bump V=1.1: MARKETING_VERSION 1.1, CURRENT_PROJECT_VERSION +1 (Sparkle compares that number).
bump:
	@test -n "$(V)" || (echo "Usage: make bump V=1.1"; exit 1)
	@NEXT=$$(( $(BUILD_NUMBER) + 1 )); \
	sed -i '' "s/MARKETING_VERSION = [^;]*;/MARKETING_VERSION = $(V);/g; s/CURRENT_PROJECT_VERSION = [^;]*;/CURRENT_PROJECT_VERSION = $$NEXT;/g" $(PBX); \
	echo "Version $(V) (build $$NEXT)"

release: check-repo
	@echo "Building Statsly $(VERSION) (build $(BUILD_NUMBER)) for $(REPO), signing: $(if $(DEVID),$(DEVID),ad-hoc)"
	xcodebuild -project Statsly.xcodeproj -scheme Statsly -configuration Release \
		-destination 'generic/platform=macOS' -derivedDataPath "$(RELEASE_DERIVED)" -quiet \
		STATSLY_GITHUB_REPO=$(REPO) $(SIGN_FLAGS) clean build
	@/usr/libexec/PlistBuddy -c 'Print :StatslyGitHubRepo' "$(RELEASE_APP)/Contents/Info.plist" | grep -qx "$(REPO)" \
		|| (echo "Update feed repository missing from the build"; exit 1)
	codesign --verify --deep --strict "$(RELEASE_APP)"
	@# Launch test: the binary must load all its frameworks (Sparkle) and run.
	"$(RELEASE_APP)/Contents/MacOS/Statsly" --print-snapshot >/dev/null \
		|| (echo "Release build failed to launch"; exit 1)
	mkdir -p dist
	scripts/make-dmg.sh "$(RELEASE_APP)" "$(DMG)"
ifneq ($(DEVID),)
	codesign --sign "$(DEVID)" --timestamp "$(DMG)"
	xcrun notarytool submit "$(DMG)" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "$(DMG)"
endif
	@echo "Next: make appcast REPO=$(REPO)"

# Signs the disk image for Sparkle with the Keychain key and writes dist/appcast.xml.
# Optional release notes: dist/Statsly-<version>.md (or .html) next to the .dmg.
appcast: check-repo
	@test -f "$(DMG)" || (echo "Run make release first ($(DMG) not found)"; exit 1)
	"$(SPARKLE_BIN)/generate_appcast" --account statsly --maximum-versions 1 --embed-release-notes \
		--download-url-prefix "https://github.com/$(REPO)/releases/download/v$(VERSION)/" \
		--link "https://github.com/$(REPO)" dist
	@grep -q 'sparkle:edSignature' dist/appcast.xml || (echo "appcast.xml has no signature"; exit 1)
	@echo "Create the GitHub release v$(VERSION) and attach $(DMG) and dist/appcast.xml"

# README images, rendered from mock data only.
screenshots: build
	"$(DERIVED)/Build/Products/Debug/Statsly.app/Contents/MacOS/Statsly" --render-screenshots "$(CURDIR)/docs/screenshots"

clean:
	rm -rf "$(DERIVED)" "$(PKG_BUILD)" "$(RELEASE_DERIVED)" dist
