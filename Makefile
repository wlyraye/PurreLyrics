DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/PurreLyrics.app
CLANG_CACHE := $(abspath build/clang-module-cache)
SWIFT_CACHE := $(abspath build/swift-module-cache)

.PHONY: gen build test-core verify run install clean

gen:
	xcodegen generate --quiet

build: gen
	xcodebuild -project PurreLyrics.xcodeproj -scheme PurreLyrics -configuration Debug \
	  -destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED) -quiet build
	touch $(APP)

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

install: build
	-osascript -e 'quit app "PurreLyrics"'
	-pkill -x PurreLyrics
	sleep 0.25
	rm -rf /Applications/PurreLyrics.app
	ditto $(APP) /Applications/PurreLyrics.app
	touch /Applications/PurreLyrics.app
	open /Applications/PurreLyrics.app

clean:
	rm -rf build PurreLyrics.xcodeproj Core/.build
