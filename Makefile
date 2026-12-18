# HQ developer commands. Run `make help` to list them.
.PHONY: help bootstrap privacy-check gen build build-mac build-ios build-ipad test test-scripts test-docker \
	snapshots shot shots lint format check

# Use the full Xcode even when xcode-select points at the Command Line Tools (CLAUDE.md, Environment).
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

IPHONE ?= iPhone 18 Pro
IPAD ?= iPad Pro 13-inch (M5)
# Snapshot recording: missing (default), all, failed or never.
RECORD ?= missing
# `make shot`: the image's name, and launch arguments (CLAUDE.md), e.g. ARGS="-HQLink hq://gallery/controls".
SHOT ?= shot
ARGS ?=
DERIVED := build/DerivedData
# SQLiteData's dependencies use Swift macros. Xcode asks a person to trust each macro package, which a
# script can't do, so command-line builds skip that check. They run the same macros, pinned in
# Package.resolved, that `make test` already runs.
MACROS := -skipMacroValidation
XCODEBUILD := xcodebuild -quiet $(MACROS) -project HQ.xcodeproj -scheme HQ -derivedDataPath $(DERIVED)
SWIFT_SOURCES := App Packages/HQKit/Sources Packages/HQKit/Tests Packages/HQKit/Package.swift
# The Linux image for `make test-docker`: the official Swift image matching Xcode's toolchain (ADR 0014).
SWIFT_IMAGE ?= swift:6.4.4-noble
HQKIT := $(CURDIR)/Packages/HQKit

help: ## List the commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-15s %s\n", $$1, $$2}'

bootstrap: ## Turn on the privacy hooks (run once per clone)
	git config core.hooksPath .githooks
	chmod +x .githooks/* scripts/*.sh
	@test -f private/denylist.txt || echo "Note: private/denylist.txt is missing, so the privacy check will block commits until it's restored (see CLAUDE.md)."

privacy-check: ## Check staged files and the git identity for personal data and secrets
	scripts/privacy-check.sh --staged

gen: ## Generate HQ.xcodeproj from project.yml (needs XcodeGen)
	xcodegen generate --quiet

build: build-mac build-ios build-ipad ## Build for Mac, iPhone and iPad

build-mac: gen ## Build the Mac app
	$(XCODEBUILD) -destination 'platform=macOS' build

build-ios: gen ## Build for the iPhone simulator
	$(XCODEBUILD) -destination 'platform=iOS Simulator,name=$(IPHONE),OS=latest' build

build-ipad: gen ## Build for the iPad simulator
	$(XCODEBUILD) -destination 'platform=iOS Simulator,name=$(IPAD),OS=latest' build

# The import check fails the build when a target imports a module it doesn't declare, which keeps
# feature modules from importing each other.
test: ## Run the unit tests on the Mac
	cd Packages/HQKit && swift test --explicit-target-dependency-import-check error

test-scripts: ## Test the privacy check, with macOS's bash 3.2
	/bin/bash scripts/test-privacy-check.sh

# Only the package's manifest, sources and tests go in, read-only, with no network. On Linux the
# manifest declares just the portable targets. Builds are cached in the hq-swift-build volume.
test-docker: ## Run the portable Swift tests and the script tests in a Linux container
	@docker info >/dev/null 2>&1 || { echo "Docker isn't running. Start Docker Desktop, then try again." >&2; exit 1; }
	docker run --rm --network none \
		-v "$(HQKIT)/Package.swift:/src/Package.swift:ro" \
		-v "$(HQKIT)/Sources:/src/Sources:ro" \
		-v "$(HQKIT)/Tests:/src/Tests:ro" \
		-v "$(CURDIR)/scripts:/scripts:ro" \
		-v hq-swift-build:/build \
		-w /src $(SWIFT_IMAGE) \
		bash -c 'swift test --scratch-path /build && bash /scripts/test-privacy-check.sh'

# Uses Xcode's default DerivedData: the simulator can't load test bundles from inside ~/Documents.
snapshots: ## Run the snapshot tests on the iPhone simulator (RECORD=all re-records)
	cd Packages/HQKit && TEST_RUNNER_SNAPSHOT_TESTING_RECORD=$(RECORD) xcodebuild -quiet $(MACROS) test -scheme HQKit \
		-destination 'platform=iOS Simulator,name=$(IPHONE),OS=latest' -only-testing:SnapshotTests

shot: build-ios ## Build, then screenshot one screen on the iPhone simulator (SHOT=name ARGS="...")
	scripts/shots.sh --one "$(SHOT)" $(ARGS)

shots: build-ios ## Screenshot every phase and accessibility mode on iPhone and iPad
	scripts/shots.sh

lint: ## Check formatting with swift-format
	xcrun swift-format lint --recursive --strict $(SWIFT_SOURCES)

format: ## Reformat the Swift code with swift-format
	xcrun swift-format format --recursive --in-place $(SWIFT_SOURCES)

check: lint test test-scripts test-docker snapshots build ## Run every automated check (before a commit)
