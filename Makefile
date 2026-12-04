.PHONY: project build test uitest lint format run clean

project:            ## Generate Hoot.xcodeproj from project.yml
	xcodegen generate

build: project      ## Build the app (unsigned, Debug)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -configuration Debug -destination 'platform=macOS' \
		-derivedDataPath build CODE_SIGNING_ALLOWED=NO build

test:               ## Run package unit tests
	swift test --package-path Packages/HootKit

lint:               ## Lint and check formatting
	swiftlint --strict
	swiftformat --lint .

format:             ## Apply formatting
	swiftformat .

run: build          ## Build and launch the app
	open build/Build/Products/Debug/Hoot.app

clean:
	rm -rf build Packages/HootKit/.build Hoot.xcodeproj

uitest: project     ## Run UI tests against the real app (needs UI automation permission)
	xcodebuild -project Hoot.xcodeproj -scheme Hoot -destination 'platform=macOS' \
		-derivedDataPath build test
