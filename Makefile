DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/PurreLyrics.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/PurreLyrics.app
RELEASE_DIR := build/release
VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" App/Resources/Info.plist 2>/dev/null || echo "0.1.0")
CLANG_CACHE := $(abspath build/clang-module-cache)
SWIFT_CACHE := $(abspath build/swift-module-cache)

.PHONY: gen build release-build release test-core verify run install clean

gen:
	xcodegen generate --quiet

build: gen
	xcodebuild -project PurreLyrics.xcodeproj -scheme PurreLyrics -configuration Debug \
	  -destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED) -quiet build
	touch $(APP)

release-build: gen
	xcodebuild -project PurreLyrics.xcodeproj -scheme PurreLyrics -configuration Release \
	  -destination 'generic/platform=macOS' ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
	  -derivedDataPath $(DERIVED) -quiet build
	codesign --verify --deep --strict $(RELEASE_APP)
	touch $(RELEASE_APP)

release: test-core release-build
	rm -rf $(RELEASE_DIR)
	mkdir -p $(RELEASE_DIR)/dmg-stage
	ditto $(RELEASE_APP) $(RELEASE_DIR)/dmg-stage/PurreLyrics.app
	ln -s /Applications $(RELEASE_DIR)/dmg-stage/Applications
	hdiutil create -volname "PurreLyrics $(VERSION)" \
	  -srcfolder $(RELEASE_DIR)/dmg-stage \
	  -ov -format UDZO "$(RELEASE_DIR)/PurreLyrics-$(VERSION).dmg"
	ditto -c -k --sequesterRsrc --keepParent $(RELEASE_APP) "$(RELEASE_DIR)/PurreLyrics-$(VERSION).zip"
	rm -rf $(RELEASE_DIR)/dmg-stage
	(cd $(RELEASE_DIR) && shasum -a 256 "PurreLyrics-$(VERSION).dmg" "PurreLyrics-$(VERSION).zip" > SHA256SUMS.txt)
	@echo "Release artifacts ready in $(RELEASE_DIR)/:"
	@ls -lh $(RELEASE_DIR)/

test-core:
	mkdir -p $(CLANG_CACHE) $(SWIFT_CACHE)
	CLANG_MODULE_CACHE_PATH=$(CLANG_CACHE) swift test --package-path Core \
	  -Xswiftc -module-cache-path -Xswiftc $(SWIFT_CACHE)

verify:
	$(MAKE) build
	$(MAKE) test-core

run: build
	-pkill -x PurreLyrics
	sleep 0.25
	open $(APP)

install: release-build
	-osascript -e 'quit app "PurreLyrics"'
	-pkill -x PurreLyrics
	sleep 0.25
	rm -rf /Applications/PurreLyrics.app
	ditto $(RELEASE_APP) /Applications/PurreLyrics.app
	touch /Applications/PurreLyrics.app
	open /Applications/PurreLyrics.app

clean:
	rm -rf build PurreLyrics.xcodeproj Core/.build
