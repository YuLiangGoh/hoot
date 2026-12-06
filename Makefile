.PHONY: project build test uitest lint format run clean tokens gallery design-previews demo

project:            ## Generate Hoot.xcodeproj from project.yml
	xcodegen generate

build: project      ## Build the app (unsigned, Debug)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Debug -destination 'platform=macOS' \
		-derivedDataPath build CODE_SIGNING_ALLOWED=NO build

test:               ## Run package unit tests
	swift test --package-path Packages/HootKit

lint:               ## Lint, check formatting, check generated tokens are current
	swiftlint --strict
	swiftformat --lint .
	swift scripts/gen-tokens.swift --check

tokens:             ## Regenerate HootDesign tokens from doc/Hoot/tokens.json
	swift scripts/gen-tokens.swift

gallery: build      ## Open the debug design gallery (every component, Light and Dark)
	open build/Build/Products/Debug/Hoot.app --args -HootDesignGallery

demo: build         ## Open the popover with fixture repositories (SCENARIO=mixed|clean|empty|loading|edge|stress|groups)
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
