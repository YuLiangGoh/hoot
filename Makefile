.PHONY: project build release test uitest lint format run clean tokens icon banner gallery design-previews demo

project:            ## Generate Hoot.xcodeproj from project.yml
	xcodegen generate

build: project      ## Build the app (Debug, ad-hoc signed)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Debug -destination 'platform=macOS' \
		-derivedDataPath build CODE_SIGNING_ALLOWED=NO build
	@# A linker-only signature (identifier "Hoot", Info.plist not bound) makes macOS refuse notification
	@# permission outright. No hardened runtime: it would reject Xcode's separate Hoot.debug.dylib.
	codesign --force --deep --timestamp=none --sign - --entitlements Hoot/Hoot.entitlements build/Build/Products/Debug/Hoot.app

RELEASE_APP = build/Release/Build/Products/Release/Hoot.app

release: project    ## Build build/Hoot.zip for a GitHub release (universal, ad-hoc signed: no Developer ID yet)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Release -destination 'platform=macOS' \
		-derivedDataPath build/Release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO clean build
	codesign --force --deep --options runtime --timestamp=none --sign - --entitlements Hoot/Hoot.entitlements $(RELEASE_APP)
	codesign --verify --deep --strict $(RELEASE_APP)
	rm -f build/Hoot.zip
	ditto -c -k --sequesterRsrc --keepParent $(RELEASE_APP) build/Hoot.zip
	@echo "build/Hoot.zip: Hoot $$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' $(RELEASE_APP)/Contents/Info.plist)"

test:               ## Run package unit tests
	swift test --package-path Packages/HootKit

lint:               ## Lint, check formatting, check generated tokens are current
	swiftlint --strict
	swiftformat --lint .
	swift scripts/gen-tokens.swift --check

tokens:             ## Regenerate HootDesign tokens from design/tokens.json
	swift scripts/gen-tokens.swift

icon:               ## Redraw the app icon (Hoot/Assets.xcassets/AppIcon.appiconset) from the app's own owl
	mkdir -p build
	xcrun swiftc -o build/gen-app-icon scripts/app-icon/main.swift $(addprefix Packages/HootKit/Sources/HootDesign/Components/,OwlDrawing.swift SVGPath.swift)
	build/gen-app-icon

banner:             ## Redraw the README banners and the social preview (screenshots/) from the app's own owl
	mkdir -p build
	xcrun swiftc -o build/gen-banner scripts/banner/main.swift $(addprefix Packages/HootKit/Sources/HootDesign/Components/,OwlDrawing.swift SVGPath.swift)
	build/gen-banner

gallery: build      ## Open the debug design gallery (every component, Light and Dark)
	open build/Build/Products/Debug/Hoot.app --args -HootDesignGallery

demo: build         ## Open the popover with fixture repositories (SCENARIO=mixed|clean|empty|loading|edge|stress|groups|graph|merge)
	open build/Build/Products/Debug/Hoot.app --args -HootDemo $(or $(SCENARIO),mixed) -HootOpenPopoverOnLaunch

design-previews:    ## Render the design's HTML previews to build/design-previews (needs Chrome)
	scripts/render-design-previews.sh

format:             ## Apply formatting
	swiftformat .

run: build          ## Build and launch the app
	open build/Build/Products/Debug/Hoot.app

clean:
	rm -rf build Packages/HootKit/.build Hoot.xcodeproj

uitest: project     ## Run UI tests against the real app (needs UI automation permission)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -destination 'platform=macOS' \
		-derivedDataPath build test
