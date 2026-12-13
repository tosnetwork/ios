SHELL := /bin/sh

.PHONY: \
	locale \
	analytics \
	format \
	hooks \
	setup \
	tonconnect_generate \
	compile \
	prepare_privacy_native \
	archive_v1_release \
	test \
	test_all \
	test_tos_live \
	test_ui \
	test_brand_boundary \
	test_v1_runtime_secrets \
	test_v1_static \
	test_v1_acceptance

locale:
	@scripts/require_tool.sh swiftgen "brew install swiftgen"
	swiftgen config run --config "./LocalPackages/TKLocalize/codegen/swiftgen.yml"

analytics:
	@scripts/analytics/sync_models.sh

format:
	@scripts/require_tool.sh swiftformat "brew install swiftformat"
	swiftformat --config "./.swiftformat" "."

hooks:
	@scripts/hooks/setup_hooks.sh

setup:
	@scripts/setup.sh

tonconnect_generate:
	@scripts/tonconnect_apigen/generate_api.sh

# Build

BUILD_DIR := ./build
BUILD_JOBS ?= 4
TOS_PRIVACY_PROVING ?= 0

prepare_quantum_fee_state:
	python3 scripts/build_quantum_fee_state.py

prepare_privacy_native:
	python3 scripts/build_privacy_native.py --platform ios $(if $(filter 1,$(TOS_PRIVACY_PROVING)),--proving)

prepare_quantum_proof:
	python3 scripts/build_quantum_proof.py

compile: prepare_quantum_fee_state prepare_quantum_proof prepare_privacy_native
	@scripts/require_tool.sh xcbeautify "brew install xcbeautify"
	mkdir -p $(BUILD_DIR)
	echo 'building TosWallet...' && \
		set -o pipefail; \
		SWIFTPM_CACHE_PATH=$(BUILD_DIR)/swiftpm-cache \
		SWIFTPM_CONFIG_DIR=$(BUILD_DIR)/swiftpm-config \
		CLANG_MODULE_CACHE_PATH=$(BUILD_DIR)/clang-module-cache \
		CLONED_SOURCE_PACKAGES_DIR=$(BUILD_DIR)/SourcePackages \
		xcodebuild -jobs $(BUILD_JOBS) \
		-project TosWallet.xcodeproj \
		-scheme TosWallet \
		-configuration TosWalletDebug \
		-destination 'generic/platform=iOS Simulator' \
		-disableAutomaticPackageResolution \
		-onlyUsePackageVersionsFromResolvedFile \
		-skipPackageUpdates \
		-derivedDataPath $(BUILD_DIR)/DerivedData \
		-clonedSourcePackagesDirPath $(BUILD_DIR)/SourcePackages \
		build 2>&1 | tee $(BUILD_DIR)/compile-raw.log | xcbeautify

archive_v1_release: prepare_quantum_fee_state prepare_quantum_proof prepare_privacy_native
ifneq ($(strip $(TOS_PRIVACY_RELEASE_DIR)),)
	@test "$(TOS_PRIVACY_PROVING)" = 1
	@test -s "$(TOS_PRIVACY_RELEASE_DIR)/relay.json"
	@test -s "$(TOS_PRIVACY_RELEASE_DIR)/pool.json"
	@test -d "$(TOS_PRIVACY_RELEASE_DIR)/phase1"
	@test -d "$(TOS_PRIVACY_RELEASE_DIR)/ceremony"
endif
	@scripts/require_tool.sh xcbeautify "brew install xcbeautify"
	@mkdir -p $(BUILD_DIR)/release-archive
	@echo 'archiving unsigned TOS Wallet release...' && \
		set -o pipefail; \
		SWIFTPM_CONFIG_DIR=$(BUILD_DIR)/swiftpm-config \
		CLANG_MODULE_CACHE_PATH=$(BUILD_DIR)/clang-module-cache \
		xcodebuild -jobs $(BUILD_JOBS) \
		-project TosWallet.xcodeproj \
		-scheme TosWallet \
		-configuration TosWalletRelease \
		-destination 'generic/platform=iOS' \
		-derivedDataPath $(BUILD_DIR)/DerivedData-release \
		-clonedSourcePackagesDirPath $(BUILD_DIR)/SourcePackages \
		-disableAutomaticPackageResolution \
		-onlyUsePackageVersionsFromResolvedFile \
		-skipPackageUpdates \
		CODE_SIGNING_ALLOWED=NO \
		CODE_SIGNING_REQUIRED=NO \
		archive \
		-archivePath $(BUILD_DIR)/release-archive/TOSWallet.xcarchive | xcbeautify
ifneq ($(strip $(TOS_PRIVACY_RELEASE_DIR)),)
	@set -e; \
		destination="$(BUILD_DIR)/release-archive/TOSWallet.xcarchive/Products/Applications/TOS Wallet.app/PrivacyPayment"; \
		mkdir "$$destination"; \
		for entry in relay.json pool.json phase1 ceremony; do \
			ditto "$(TOS_PRIVACY_RELEASE_DIR)/$$entry" "$$destination/$$entry"; \
		done
endif
	python3 scripts/tests/check_release_test_hooks.py "$(BUILD_DIR)/release-archive/TOSWallet.xcarchive/Products/Applications/TOS Wallet.app"

# Test

TEST_DESTINATION ?= platform=iOS Simulator,name=iPhone 17
TEST_ONLY ?=
# Expected guard-deletion failures need XCTest receipts, not a full sysdiagnose.
# Other suites retain the usual diagnostics; callers may override either mode.
TEST_DIAGNOSTICS ?= $(if $(findstring TOSQuantum,$(TEST_ONLY)),never,on-failure)
TOS_UI_RPC_URL ?= http://127.0.0.1:18645
TEST_BUILD_DIR ?= $(BUILD_DIR)
TEST_BUILD_ROOT := $(abspath $(TEST_BUILD_DIR))
TEST_DERIVED_DATA_PATH ?= $(TEST_BUILD_ROOT)/DerivedData
TEST_CONFIGURATION ?= TosWalletDebug
TEST_PACKAGE_RESOURCE_BUNDLE_PATH ?= $(abspath $(TEST_DERIVED_DATA_PATH))/Build/Products/$(TEST_CONFIGURATION)-iphonesimulator
LAYOUT_SMALL_DESTINATION ?= platform=iOS Simulator,name=iPhone 17e,OS=26.5
LAYOUT_LARGE_DESTINATION ?= platform=iOS Simulator,name=iPhone 17 Pro Max,OS=26.5

test: test_all

test_brand_boundary:
	@sh scripts/tests/test_brand_boundary.sh

test_v1_runtime_secrets:
	@TOS_TEST_DESTINATION='$(TEST_DESTINATION)' sh scripts/tests/test_v1_runtime_secrets.sh

.PHONY: test_classic_recovery_fixture
test_classic_recovery_fixture:
	python3 scripts/tests/test_classic_recovery_fixture.py

test_v1_static: compile test_brand_boundary
	@sh scripts/tests/test_v1_static.sh "$(BUILD_DIR)/DerivedData/Build/Products/TosWalletDebug-iphonesimulator/TOS Wallet.app"

test_v1_acceptance: test_v1_static test_all test_tos_live test_ui test_ui_layout_matrix

test_ui_layout_matrix:
	$(MAKE) test_ui TEST_ONLY=TOSWalletUITests/TOSWalletUITests/testV1OnboardingLayoutAndContrastAcrossAppearanceAndTextSizes TEST_DESTINATION='$(LAYOUT_SMALL_DESTINATION)'
	@TOS_TEST_DESTINATION='$(LAYOUT_SMALL_DESTINATION)' python3 scripts/tests/ios_test_simulator.py --shutdown
	$(MAKE) test_ui TEST_ONLY=TOSWalletUITests/TOSWalletUITests/testV1OnboardingLayoutAndContrastAcrossAppearanceAndTextSizes TEST_DESTINATION='$(LAYOUT_LARGE_DESTINATION)'
	@TOS_TEST_DESTINATION='$(LAYOUT_LARGE_DESTINATION)' python3 scripts/tests/ios_test_simulator.py --shutdown

test_v1_performance:
	TOS_TEST_DESTINATION='$(TEST_DESTINATION)' TOS_TEST_DERIVED_DATA_PATH='$(TEST_DERIVED_DATA_PATH)' python3 scripts/tests/test_v1_performance.py

test_all:
	$(MAKE) test_core_swift
	$(MAKE) test_tron_swift
	$(MAKE) test_tkcryptokit
	$(MAKE) test_tkcore_package
	$(MAKE) test_tklocalize_package
	$(MAKE) test_tkchart_package
	$(MAKE) test_tkagentcommerce

TEST_ACTION ?= $(if $(TEST_RUN_FILE),test-without-building,test)

test_project_scheme: $(if $(TEST_RUN_FILE),,prepare_quantum_fee_state prepare_quantum_proof prepare_privacy_native)
	@scripts/require_tool.sh xcbeautify "brew install xcbeautify"
	@mkdir -p $(TEST_BUILD_ROOT) \
		$(TEST_BUILD_ROOT)/swiftpm-cache \
		$(TEST_BUILD_ROOT)/swiftpm-config \
		$(TEST_BUILD_ROOT)/clang-module-cache \
		$(TEST_BUILD_ROOT)/SourcePackages \
		$(TEST_BUILD_ROOT)/TestResults
	@test -n "$(SCHEME)" || (echo "SCHEME is required"; exit 1)
	@echo 'running $(SCHEME) tests...' && \
		set -o pipefail; \
		result_bundle="$(TEST_BUILD_ROOT)/TestResults/$(SCHEME)-$$(date +%Y%m%dT%H%M%S)-$$$$.xcresult"; \
		SWIFTPM_CONFIG_DIR=$(TEST_BUILD_ROOT)/swiftpm-config \
		CLANG_MODULE_CACHE_PATH=$(TEST_BUILD_ROOT)/clang-module-cache \
		TEST_RUNNER_TOS_PRIVACY_LIVE_CONFIG='$(TOS_PRIVACY_LIVE_CONFIG)' \
		TEST_RUNNER_TOS_PRIVACY_PAYMENT_FIXTURE='$(TOS_PRIVACY_PAYMENT_FIXTURE)' \
		TEST_RUNNER_TOS_PRIVACY_TEST_RECIPIENT='$(TOS_PRIVACY_TEST_RECIPIENT)' \
		TEST_RUNNER_TOS_PRIVACY_UI_SUBMIT='$(TOS_PRIVACY_UI_SUBMIT)' \
		TEST_RUNNER_TOS_PRIVACY_UI_USE_EXISTING_WALLET='$(TOS_PRIVACY_UI_USE_EXISTING_WALLET)' \
		TEST_RUNNER_TOS_PRIVACY_UI_RESTORE_BACKUP='$(TOS_PRIVACY_UI_RESTORE_BACKUP)' \
		TEST_RUNNER_TOS_PRIVACY_UI_EXPECTED_BALANCE='$(TOS_PRIVACY_UI_EXPECTED_BALANCE)' \
		TEST_RUNNER_TOS_PRIVACY_UI_SUBMIT_DEPOSIT='$(TOS_PRIVACY_UI_SUBMIT_DEPOSIT)' \
		TEST_RUNNER_TOS_PRIVACY_UI_LOST_RESPONSE='$(TOS_PRIVACY_UI_LOST_RESPONSE)' \
		TEST_RUNNER_TOS_PRIVACY_UI_TOR_UNAVAILABLE='$(TOS_PRIVACY_UI_TOR_UNAVAILABLE)' \
		TEST_RUNNER_TOS_PRIVACY_UI_INSUFFICIENT='$(TOS_PRIVACY_UI_INSUFFICIENT)' \
		TEST_RUNNER_TOS_PRIVACY_UI_FUNDED_PHRASE='$(TOS_PRIVACY_UI_FUNDED_PHRASE)' \
		TEST_RUNNER_TOS_PQ_CHAIN_TIME='$(TOS_PQ_CHAIN_TIME)' \
		TEST_RUNNER_TOS_PQ_NONCE='$(TOS_PQ_NONCE)' \
		TEST_RUNNER_TOS_UI_RPC_URL='$(TOS_UI_RPC_URL)' \
		TEST_RUNNER_TOS_UI_EXPECTED_RPC_URL='$(TOS_UI_RPC_URL)' \
		TEST_RUNNER_TOS_QUANTUM_GLOBAL_ID='$(TOS_QUANTUM_GLOBAL_ID)' \
		TEST_RUNNER_TOS_QUANTUM_ROOT_HASH='$(TOS_QUANTUM_ROOT_HASH)' \
		TEST_RUNNER_TOS_QUANTUM_FILE_HASH='$(TOS_QUANTUM_FILE_HASH)' \
		TEST_RUNNER_TOS_QUANTUM_CREATED_ID='$(TOS_QUANTUM_CREATED_ID)' \
		TEST_RUNNER_TOS_QUANTUM_COLD_RECOVERY_CONTROL='$(TOS_QUANTUM_COLD_RECOVERY_CONTROL)' \
		TEST_RUNNER_TOS_QUANTUM_APP_PAYMENT_CANDIDATE='$(TOS_QUANTUM_APP_PAYMENT_CANDIDATE)' \
		TEST_RUNNER_TOS_QUANTUM_RETIREMENT_LIVE='$(TOS_QUANTUM_RETIREMENT_LIVE)' \
		TEST_RUNNER_TOS_QUANTUM_EXTERNAL_HASH='$(TOS_QUANTUM_EXTERNAL_HASH)' \
		TEST_RUNNER_PACKAGE_RESOURCE_BUNDLE_PATH='$(TEST_PACKAGE_RESOURCE_BUNDLE_PATH)' \
		xcodebuild -jobs $(BUILD_JOBS) \
		$(if $(TEST_RUN_FILE),-xctestrun "$(TEST_RUN_FILE)",-project TosWallet.xcodeproj -scheme $(SCHEME) -configuration '$(TEST_CONFIGURATION)') \
		-destination '$(TEST_DESTINATION)' \
		-disableAutomaticPackageResolution \
		-onlyUsePackageVersionsFromResolvedFile \
		-skipPackageUpdates \
		-parallel-testing-enabled NO \
		-collect-test-diagnostics $(TEST_DIAGNOSTICS) \
		$(if $(TEST_RUN_FILE),,-derivedDataPath $(TEST_DERIVED_DATA_PATH)) \
		-resultBundlePath "$$result_bundle" \
		-clonedSourcePackagesDirPath $(TEST_BUILD_ROOT)/SourcePackages \
		-packageCachePath $(TEST_BUILD_ROOT)/swiftpm-cache \
		SWIFT_SUPPRESS_WARNINGS=NO \
		$(if $(TEST_HOST),TEST_HOST="$(TEST_HOST)",) \
		$(TEST_ACTION) $(if $(TEST_ONLY),-only-testing:$(TEST_ONLY),) 2>&1 | tee $(TEST_BUILD_ROOT)/tests-$(SCHEME)-raw.log | xcbeautify

test_core_swift: SCHEME=WalletCore
test_core_swift: test_project_scheme

test_tron_swift_package: SCHEME=TronSwift
test_tron_swift_package: test_project_scheme

test_tkcore_package: SCHEME=TKCore
test_tkcore_package: test_project_scheme

test_tklocalize_package: SCHEME=TKLocalize
test_tklocalize_package: test_project_scheme

test_tkchart_package: SCHEME=TKChart
test_tkchart_package: test_project_scheme

test_tkagentcommerce: SCHEME=TKAgentCommerce
test_tkagentcommerce: test_project_scheme

test_core_components: SCHEME=WalletCore
test_core_components: TEST_ONLY=CoreComponentsTests
test_core_components: test_project_scheme

test_keeper_core: SCHEME=WalletCore
test_keeper_core: TEST_ONLY=KeeperCoreTests
test_keeper_core: test_project_scheme

test_tos_live: SCHEME=WalletCore
test_tos_live: TEST_ONLY=KeeperCoreTests/TOSRPCLiveIntegrationTests
test_tos_live: test_project_scheme

test_ui: SCHEME=TOSWalletUITests
test_ui:
	@python3 scripts/tests/tos_rpc_fault_proxy.py & \
	proxy_pid=$$!; \
	trap 'kill $$proxy_pid 2>/dev/null || true' EXIT INT TERM; \
	status=0; \
	$(MAKE) test_project_scheme SCHEME=$(SCHEME) TEST_ONLY='$(TEST_ONLY)' TOS_UI_RPC_URL=http://127.0.0.1:18645 || status=$$?; \
	if [ $$status -ne 0 ]; then exit $$status; fi; \
	$(MAKE) test_v1_runtime_secrets || exit $$?; \
	$(MAKE) test_v1_performance

test_wallet_core: SCHEME=WalletCore
test_wallet_core: TEST_ONLY=WalletCoreTests
test_wallet_core: test_project_scheme

test_tron_swift: SCHEME=TronSwift
test_tron_swift: TEST_ONLY=TronSwift-Tests
test_tron_swift: test_project_scheme

test_tkcryptokit: SCHEME=TronSwift
test_tkcryptokit: TEST_ONLY=TKCryptoKit-Tests
test_tkcryptokit: test_project_scheme

test_tkcore: SCHEME=TKCore
test_tkcore: TEST_ONLY=TKCoreTests
test_tkcore: test_project_scheme

test_tklocalize: SCHEME=TKLocalize
test_tklocalize: TEST_ONLY=TKLocalizeTests
test_tklocalize: test_project_scheme

test_tkchart: SCHEME=TKChart
test_tkchart: TEST_ONLY=TKChartTests
test_tkchart: test_project_scheme

.PHONY: test_quantum_self_pay_native
test_quantum_self_pay_native:
	python3 scripts/test_quantum_self_pay_native.py --output build/quantum-self-pay-native
