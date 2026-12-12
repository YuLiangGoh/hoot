.PHONY: project build release test uitest lint format run clean tokens icon banner dmg-background gallery design-previews demo

project:            ## Generate Hoot.xcodeproj from project.yml
	xcodegen generate

build: project      ## Build the app (Debug, ad-hoc signed)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Debug -destination 'platform=macOS' \
		-derivedDataPath build CODE_SIGNING_ALLOWED=NO build
	@# A linker-only signature (identifier "Hoot", Info.plist not bound) makes macOS refuse notification
	@# permission outright. No hardened runtime: it would reject Xcode's separate Hoot.debug.dylib.
	codesign --force --deep --timestamp=none --sign - --entitlements Hoot/Hoot.entitlements build/Build/Products/Debug/Hoot.app

RELEASE_APP = build/Release/Build/Products/Release/Hoot.app

release: project    ## Build build/Hoot.dmg for a GitHub release (universal; ad-hoc signed unless SIGN_IDENTITY is set, see scripts/package-release.sh)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Release -destination 'platform=macOS' \
		-derivedDataPath build/Release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO clean build
	scripts/package-release.sh $(RELEASE_APP) build/Hoot.dmg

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

dmg-background:     ## Redraw the background of the download's window (scripts/dmg) from the app's own owl
	mkdir -p build
	xcrun swiftc -o build/gen-dmg-background scripts/dmg/main.swift $(addprefix Packages/HootKit/Sources/HootDesign/Components/,OwlDrawing.swift SVGPath.swift)
	build/gen-dmg-background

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
