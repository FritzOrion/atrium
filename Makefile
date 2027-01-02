# Atrium developer commands. Run `make help` to list them.
.PHONY: help bootstrap privacy-check gen build build-mac build-ios build-ipad test test-ios test-scripts test-docker \
	test-sync-service cloudflare-login sync-deploy sync-setup-code sync-check test-sync test-sync-breaks sync-speed \
	restore-drill snapshots shot shots contrast hitches iphone signin-test-app sync-test-build sync-test-app test-sync-app \
	lint format check

# Use the full Xcode even when xcode-select points at the Command Line Tools (CLAUDE.md, Environment).
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

IPHONE ?= iPhone 18 Pro
IPAD ?= iPad Pro 13-inch (M5)
# Snapshot recording: missing (default), all, failed or never.
RECORD ?= missing
# `make test-sync`: the random histories to run, such as 37 or 1-400. Each gives two, one with a rewind.
SEEDS ?= 1-20
# `make test-sync-breaks`: the numbers of the safeguards to take out. Nothing means all of them.
BREAKS ?=
# `make shot`: the image's name, and launch arguments (CLAUDE.md), e.g. ARGS="-AtriumLink atrium://gallery/controls".
SHOT ?= shot
ARGS ?=
DERIVED := build/DerivedData
# SQLiteData's dependencies use Swift macros. Xcode asks a person to trust each macro package, which a
# script can't do, so command-line builds skip that check. They run the same macros, pinned in
# Package.resolved, that `make test` already runs.
MACROS := -skipMacroValidation
XCODEBUILD := xcodebuild -quiet $(MACROS) -project Atrium.xcodeproj -scheme Atrium -derivedDataPath $(DERIVED)
SWIFT_SOURCES := App Packages/AtriumKit/Sources Packages/AtriumKit/Tests Packages/AtriumKit/Package.swift
# The Linux image for `make test-docker`: the official Swift image matching Xcode's toolchain (ADR 0014).
SWIFT_IMAGE ?= swift:6.4.4-noble
ATRIUMKIT := $(CURDIR)/Packages/AtriumKit

help: ## List the commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-17s %s\n", $$1, $$2}'

bootstrap: ## Turn on the privacy hooks (run once per clone)
	git config core.hooksPath .githooks
	chmod +x .githooks/* scripts/*.sh
	@test -f private/denylist.txt || echo "Note: private/denylist.txt is missing, so the privacy check will block commits until it's restored (see CLAUDE.md)."

privacy-check: ## Check staged files and the git identity for personal data and secrets
	scripts/privacy-check.sh --staged

gen: ## Generate Atrium.xcodeproj from project.yml (needs XcodeGen)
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
	scripts/clear-test-databases.sh
	cd Packages/AtriumKit && swift test --explicit-target-dependency-import-check error

# Tests whose subject only exists on iOS, such as keeping Atrium's folders out of device backups. Like the
# snapshots, they use Xcode's default DerivedData.
test-ios: ## Run the tests that need iOS on the iPhone simulator
	cd Packages/AtriumKit && xcodebuild -quiet $(MACROS) test -scheme AtriumKit-Package \
		-destination 'platform=iOS Simulator,name=$(IPHONE),OS=latest' \
		-only-testing:CoreTests -only-testing:WebEmbeddingTests

test-scripts: ## Test the privacy check, with macOS's bash 3.2
	/bin/bash scripts/test-privacy-check.sh

# Only the package's manifest, sources and tests go in, read-only, with no network. On Linux the
# manifest declares just the portable targets. Builds are cached in the atrium-swift-build volume.
test-docker: ## Run the portable Swift tests and the script tests in a Linux container
	@docker info >/dev/null 2>&1 || { echo "Docker isn't running. Start Docker Desktop, then try again." >&2; exit 1; }
	docker run --rm --network none \
		-v "$(ATRIUMKIT)/Package.swift:/src/Package.swift:ro" \
		-v "$(ATRIUMKIT)/Sources:/src/Sources:ro" \
		-v "$(ATRIUMKIT)/Tests:/src/Tests:ro" \
		-v "$(CURDIR)/scripts:/scripts:ro" \
		-v atrium-swift-build:/build \
		-w /src $(SWIFT_IMAGE) \
		bash -c 'swift test --scratch-path /build && bash /scripts/test-privacy-check.sh'

# Runs on Cloudflare's own runtime on this Mac, with no account. server/sync/local.env keeps its developer tool from sending
# usage figures.
test-sync-service: ## Check the sync service's types and run its tests (needs Node 24 and pnpm)
	cd server/sync && pnpm install --frozen-lockfile && pnpm check

# The service that's online, in the owner's own Cloudflare account. Its host and team come from Config/Private.xcconfig.
ONLINE := @cd server/sync && node --env-file=local.env
cloudflare-login: ## Log this Mac in to your Cloudflare account, for the commands below (the login stays on this Mac)
	cd server/sync && pnpm install --frozen-lockfile && pnpm wrangler login --use-keyring --scopes account:read user:read \
		workers:write workers_routes:write workers_scripts:write workers_tail:read d1:write zone:read

sync-deploy: gen test-sync-service ## Put the sync service online, once its tests pass (FIRST=yes the first time)
	$(ONLINE) tools/deploy.ts $(if $(filter yes,$(FIRST)),--first)

sync-setup-code: gen ## Make a setup code for the first device. It works for an hour
	$(ONLINE) tools/setup-code.ts

sync-check: gen ## Check that the sync service that's online refuses strangers
	$(ONLINE) tools/check.ts

# `pnpm with-service` starts the real service beside the tests, on a free port, and stops it when they end.
WITH_SERVICE := cd server/sync && pnpm install --frozen-lockfile && pnpm with-service
test-sync: ## Test the sync engine against the sync service, with 60 random histories (SEEDS=1-400 runs 1,200)
	scripts/clear-test-databases.sh
	export ATRIUM_SYNC_SEEDS=$(SEEDS) && $(WITH_SERVICE) \
		swift test --package-path "$(ATRIUMKIT)" --filter '^SyncTests\.'

test-sync-breaks: ## Take each safeguard of sync out, in a copy, and check that the tests notice (BREAKS="3 7" picks)
	cd server/sync && pnpm install --frozen-lockfile
	python3 scripts/sync-breaks.py $(BREAKS)

sync-speed: ## Time the sync of 5,000 made-up notes and count the rows D1 reads and writes, in a Release build
	export ATRIUM_SYNC_SPEED=1 && $(WITH_SERVICE) \
		swift test -c release -Xswiftc -enable-testing --package-path "$(ATRIUMKIT)" --filter '^SyncTests\.SpeedTests'

# The sync test app is a target of its own (App/SyncTest), so no other command builds it. One build serves both simulators.
# The Mac's has a folder of its own: in one folder, each build made the other compile the Swift macros again, for four minutes.
SYNC_TEST_BUILD := xcodebuild -quiet $(MACROS) -project Atrium.xcodeproj -scheme AtriumSyncTest -configuration Release \
	ONLY_ACTIVE_ARCH=YES -derivedDataPath build/SyncTest
SYNC_TEST_DEVICES := --iphone "$(IPHONE)" --ipad "$(IPAD)"
sync-test-build: gen
	$(SYNC_TEST_BUILD)/mac -destination 'platform=macOS' build
	$(SYNC_TEST_BUILD)/simulator -destination 'platform=iOS Simulator,name=$(IPHONE),OS=latest' build
	cd server/sync && pnpm install --frozen-lockfile

sync-test-app: sync-test-build ## Open the sync test app on this Mac and two simulators, with the service beside them
	@python3 scripts/sync-app.py try $(SYNC_TEST_DEVICES)

test-sync-app: sync-test-build ## Prove that three copies of the sync test app end up the same (one comes to the front)
	@python3 scripts/sync-app.py prove $(SYNC_TEST_DEVICES)

# Each half runs in a process of its own (RestoreDrill.swift). The made-up backup, its recovery code and what it holds stay
# in build/restore-drill. The first Release build takes about four minutes.
RESTORE_DRILL := cd Packages/AtriumKit && ATRIUM_RESTORE_DRILL="$(CURDIR)/build/restore-drill" \
	swift test -c release -Xswiftc -enable-testing
restore-drill: ## Back up 50,000 made-up items, delete them, and restore them with only the file and the code
	$(RESTORE_DRILL) --filter RestoreDrill/backUp
	$(RESTORE_DRILL) --skip-build --filter RestoreDrill/restore

# Uses Xcode's default DerivedData: the simulator can't load test bundles from inside ~/Documents.
snapshots: ## Run the snapshot tests on the iPhone simulator (RECORD=all re-records)
	cd Packages/AtriumKit && TEST_RUNNER_SNAPSHOT_TESTING_RECORD=$(RECORD) xcodebuild -quiet $(MACROS) test -scheme AtriumKit-Package \
		-destination 'platform=iOS Simulator,name=$(IPHONE),OS=latest' -only-testing:SnapshotTests

shot: build-ios ## Build, then screenshot one screen on the iPhone simulator (SHOT=name ARGS="...")
	scripts/shots.sh --one "$(SHOT)" $(ARGS)

shots: build-ios ## Screenshot every phase and accessibility mode on iPhone and iPad
	scripts/shots.sh

# Reads the text in the screenshots and measures it from the pixels, glass included (spike C3). It lists
# lines to look at; some are exempt, such as disabled buttons (see the top of scripts/contrast.swift).
contrast: ## List the words in `make shots`' images that measure under 4.5:1
	@mkdir -p build
	xcrun swiftc -O scripts/contrast.swift -o build/contrast
	build/contrast --json build/contrast.json build/shots/*.png

# Spike C3 (ADR 0022): Instruments records the smoothness tour in a Release build, which runs as the owner's
# copy does, built for this Mac only. Atrium's window comes to the front for about a minute, so leave the Mac
# alone while it records.
hitches: gen ## Record the smoothness tour on the Mac and report its hitches (Atrium comes to the front)
	xcodebuild -quiet $(MACROS) -project Atrium.xcodeproj -scheme Atrium -configuration Release ONLY_ACTIVE_ARCH=YES \
		-derivedDataPath build/Release -destination 'platform=macOS' build
	scripts/hitches.sh build/Release/Build/Products/Release/Atrium.app $(ARGS)

iphone: gen ## Build Atrium and install it on the paired iPhone (needs your team in Config/Private.xcconfig)
	scripts/install-iphone.sh

# Spike C1's 30-day sign-in test runs in a copy of the Mac app with its own bundle ID, name and link scheme
# (ADR 0020), so its saved sign-ins live apart from Atrium's and rebuilding Atrium can't touch them. It stays
# ad-hoc signed, even when Config/Private.xcconfig has a team: macOS ties an app's data to its signature. A
# rebuild may still look like a different app to macOS, so rebuild it only to fix the test itself.
SIGNIN_TEST_APP := $(HOME)/Applications/Atrium Sign-in Test.app
signin-test-app: gen ## Build the Mac sign-in test app (spike C1) into ~/Applications
	xcodebuild -quiet $(MACROS) -project Atrium.xcodeproj -scheme Atrium -configuration Release \
		-derivedDataPath build/SignInTest -destination 'platform=macOS' \
		ATRIUM_CODE_SIGN_STYLE=Manual ATRIUM_CODE_SIGN_IDENTITY=- ATRIUM_DEVELOPMENT_TEAM= ATRIUM_ENTITLEMENTS= \
		ATRIUM_BUNDLE_ID_SUFFIX=.signintest ATRIUM_APP_DISPLAY_NAME="Atrium Sign-in Test" ATRIUM_URL_SCHEME=atrium-signin-test \
		ATRIUM_SYNC_HOST= build
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(SIGNIN_TEST_APP)"
	ditto build/SignInTest/Build/Products/Release/Atrium.app "$(SIGNIN_TEST_APP)"
	@echo "Built $(SIGNIN_TEST_APP)"

# The `.shadow` modifier gives every layer inside a view a shadow of its own (ADR 0022). A shape style's shadow,
# `.fill(color.shadow(.drop(...)))`, falls from that one shape, so the check lets `.shadow(.` through.
lint: ## Check formatting with swift-format, and that no view takes the .shadow modifier
	xcrun swift-format lint --recursive --strict $(SWIFT_SOURCES)
	@if grep -rn -E '\.shadow\(([^.]|$$)' $(SWIFT_SOURCES); then \
		echo "No view takes the .shadow modifier (ADR 0022). It shadows each layer inside the view, the text too, and scrolling past those shadows made frames late. Give a shape's fill a drop shadow instead, as the primary button does." >&2; \
		exit 1; \
	fi

format: ## Reformat the Swift code with swift-format
	xcrun swift-format format --recursive --in-place $(SWIFT_SOURCES)

check: lint test test-scripts test-docker test-sync-service test-sync test-ios snapshots build ## Run every automated check (before a commit)
