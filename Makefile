.PHONY: build run test install
-include .local-signing.mk
SIGN_IDENTITY ?= -
build:
	xcodebuild -project Apolo.xcodeproj -scheme Apolo -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData CONFIGURATION_BUILD_DIR="$(CURDIR)/build" build
	@if [ "$(SIGN_IDENTITY)" != "-" ]; then codesign --force --options runtime --timestamp=none --sign "$(SIGN_IDENTITY)" build/Apolo.app; fi
	codesign --verify --strict build/Apolo.app
	build/Apolo.app/Contents/MacOS/Apolo --check-launch
run: build
	open build/Apolo.app
test:
	swift test
install: build
	@mkdir -p "$(HOME)/Applications"
	ditto build/Apolo.app "$(HOME)/Applications/Apolo.app"
	codesign --verify --strict "$(HOME)/Applications/Apolo.app"
	"$(HOME)/Applications/Apolo.app/Contents/MacOS/Apolo" --check-launch
