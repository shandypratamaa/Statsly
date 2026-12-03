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
# Signing, best available first:
# - "Developer ID Application": signed and notarized (credentials stored with notarytool
#   store-credentials). Opens without a warning.
# - "Apple Development": signed with your team, so the app and its widgets share data through
#   the App Group. People click Open Anyway once on first launch.
# - Neither: ad-hoc. The app runs and updates, but widgets can't get data (no team, no App Group).
# ---------------------------------------------------------------------------
PBX := Statsly.xcodeproj/project.pbxproj
VERSION := $(shell awk -F' = ' '/MARKETING_VERSION/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
BUILD_NUMBER := $(shell awk -F' = ' '/CURRENT_PROJECT_VERSION/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
RELEASE_DERIVED := $(HOME)/Library/Developer/Xcode/DerivedData/Statsly-release
RELEASE_APP := $(RELEASE_DERIVED)/Build/Products/Release/Statsly.app
DMG := dist/Statsly-$(VERSION).dmg
REPO ?= $(shell awk -F' = ' '/STATSLY_GITHUB_REPO/ {gsub(/;/,"",$$2); print $$2; exit}' $(PBX))
DEVID := $(shell security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $$2; exit}')
# A valid (unexpired) Apple Development certificate, by its SHA-1 so an expired one with the
# same name can't be picked.
DEVCERT := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ {print $$2; exit}')
NOTARY_PROFILE ?= statsly-notary
SPARKLE_BIN := $(DERIVED)/SourcePackages/artifacts/sparkle/Sparkle/bin

ifneq ($(DEVID),)
SIGNING := $(DEVID)
SIGN_FLAGS := CODE_SIGN_IDENTITY="$(DEVID)" CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER= OTHER_CODE_SIGN_FLAGS=--timestamp
else ifneq ($(DEVCERT),)
SIGNING := Apple Development ($(DEVCERT))
SIGN_FLAGS := CODE_SIGN_IDENTITY=$(DEVCERT) CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER=
else
# Ad-hoc: no hardened runtime. Its library validation refuses ad-hoc signed frameworks
# (Sparkle), so the app would crash at launch.
SIGNING := ad-hoc
SIGN_FLAGS := CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO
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
	@echo "Building Statsly $(VERSION) (build $(BUILD_NUMBER)) for $(REPO), signing: $(SIGNING)"
	xcodebuild -project Statsly.xcodeproj -scheme Statsly -configuration Release \
		-destination 'generic/platform=macOS' -derivedDataPath "$(RELEASE_DERIVED)" -quiet \
		STATSLY_GITHUB_REPO=$(REPO) $(SIGN_FLAGS) clean build
	@/usr/libexec/PlistBuddy -c 'Print :StatslyGitHubRepo' "$(RELEASE_APP)/Contents/Info.plist" | grep -qx "$(REPO)" \
		|| (echo "Update feed repository missing from the build"; exit 1)
	codesign --verify --deep --strict "$(RELEASE_APP)"
ifneq ($(SIGNING),ad-hoc)
	@# Widgets read the app's data through the App Group: both must carry it.
	@for b in "$(RELEASE_APP)" "$(RELEASE_APP)/Contents/PlugIns/StatslyWidgetExtension.appex"; do \
		codesign -d --entitlements - "$$b" 2>/dev/null | grep -q '\.statsly' \
			|| { echo "App Group missing in $$b: widgets would show sample data"; exit 1; }; \
	done
endif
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

# Signs the disk image for Sparkle with the Keychain key, makes delta updates from earlier
# releases, and writes the appcast.
# Afterwards dist/ holds only what to attach to the GitHub release (the .dmg, appcast.xml and
# the .delta files) plus the notes, so nothing old gets mixed in. Earlier disk images stay in
# dist/archive/ as bases for delta updates (the newest 4); anything older, and leftovers from
# past releases, go to dist/older/.
# Delta updates: people on one of the last 3 versions download only what changed.
# Optional release notes: dist/Statsly-<version>.md (or .html) next to the .dmg.
appcast: check-repo
	@test -f "$(DMG)" || (echo "Run make release first ($(DMG) not found)"; exit 1)
	@mkdir -p dist/archive dist/older
	@# Earlier releases' files leave dist/: disk images to the archive, the rest to older/.
	@for f in dist/*; do \
		[ -f "$$f" ] || continue; \
		case "$$f" in \
			"$(DMG)"|dist/Statsly-$(VERSION).md|dist/Statsly-$(VERSION).html) ;; \
			*.dmg) mv -f "$$f" dist/archive/ ;; \
			*) mv -f "$$f" dist/older/ ;; \
		esac; \
	done
	@cp -f "$(DMG)" dist/archive/
	@for n in dist/Statsly-$(VERSION).md dist/Statsly-$(VERSION).html; do if [ -f "$$n" ]; then cp -f "$$n" dist/archive/; fi; done
	@ls -t dist/archive/Statsly-*.dmg | tail -n +5 | while read f; do mv -f "$$f" dist/older/; done
	"$(SPARKLE_BIN)/generate_appcast" --account statsly --maximum-versions 1 --maximum-deltas 3 --embed-release-notes \
		--download-url-prefix "https://github.com/$(REPO)/releases/download/v$(VERSION)/" \
		--link "https://github.com/$(REPO)" dist/archive
	@grep -q 'sparkle:edSignature' dist/archive/appcast.xml || (echo "appcast.xml has no signature"; exit 1)
	@cp -f dist/archive/appcast.xml dist/
	@for d in $$(grep -o '[^/"]*\.delta' dist/archive/appcast.xml | sort -u); do cp -f "dist/archive/$$d" dist/; done
	@echo "Create the GitHub release v$(VERSION) and attach every file in dist/ except the notes:"
	@ls -1 dist/*.dmg dist/appcast.xml dist/*.delta 2>/dev/null | sed 's|^|  |'

# README images, rendered from mock data only.
screenshots: build
	"$(DERIVED)/Build/Products/Debug/Statsly.app/Contents/MacOS/Statsly" --render-screenshots "$(CURDIR)/docs/screenshots"

clean:
	rm -rf "$(DERIVED)" "$(PKG_BUILD)" "$(RELEASE_DERIVED)" dist
