# Prepares this Mac to build Owl's Swift code for Android. Gradle then builds it with the app:
# open android/ in Android Studio, or run ./gradlew :app:assembleDebug.
#
# `make setup` installs the swift.org toolchain named in Native/.swift-version (through swiftly) and
# its Swift SDK for Android, then links the SDK to the NDK pinned as owl.ndkVersion in
# gradle.properties. It changes no shell or system settings and is safe to rerun.

.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

SWIFTLY ?= $(HOME)/.swiftly/bin/swiftly
SWIFT ?= $(HOME)/.swiftly/bin/swift
SWIFT_VERSION := $(shell cat Native/.swift-version)
SWIFT_SDK := swift-$(SWIFT_VERSION)-RELEASE_android
SWIFT_SDK_URL := https://download.swift.org/swift-$(SWIFT_VERSION)-release/android-sdk/swift-$(SWIFT_VERSION)-RELEASE/$(SWIFT_SDK).artifactbundle.tar.gz
SWIFT_SDK_CHECKSUM := a78839edf4ec161e03b9f1e22a0ef94e565ece3f3ce5c03e3c79246c6b71f0a9
SWIFT_SDKS ?= $(HOME)/Library/org.swift.swiftpm/swift-sdks
SDK_BUNDLE := $(SWIFT_SDKS)/$(SWIFT_SDK).artifactbundle/swift-android
NDK_VERSION := $(shell sed -n 's/^owl.ndkVersion=//p' gradle.properties)
ANDROID_SDK ?= $(shell sed -n 's/^sdk.dir=//p' local.properties 2>/dev/null)
NDK := $(ANDROID_SDK)/ndk/$(NDK_VERSION)

.PHONY: help setup

help:
	@awk -F':.*## ' '/^[a-z][a-z-]*:.*## / { printf "make %-6s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo
	@echo 'Swift $(SWIFT_VERSION), NDK $(NDK_VERSION), Android SDK $(or $(ANDROID_SDK),unknown: open android/ in Android Studio once)'

setup: ## Install the pinned Swift toolchain and Swift SDK for Android, and link the SDK to the NDK
	@test -x "$(SWIFTLY)" || { echo "swiftly is not installed; see README.md"; exit 1; }
	@test -n "$(ANDROID_SDK)" || { echo "local.properties has no sdk.dir; open android/ in Android Studio once"; exit 1; }
	@test -d "$(NDK)" || { echo "NDK $(NDK_VERSION) is missing: Android Studio > SDK Manager > SDK Tools >"; \
	  echo "Show Package Details > NDK (Side by side) > $(NDK_VERSION)"; exit 1; }
	"$(SWIFTLY)" list | grep -q '$(SWIFT_VERSION)' || "$(SWIFTLY)" install $(SWIFT_VERSION)
	cd Native && { "$(SWIFT)" sdk list | grep -qx '$(SWIFT_SDK)' || "$(SWIFT)" sdk install $(SWIFT_SDK_URL) --checksum $(SWIFT_SDK_CHECKSUM); }
	@# The SDK's script relinks unconditionally; run it only when the link does not already point at this NDK.
	@if [ "$$(readlink "$(SDK_BUNDLE)/ndk-sysroot/usr/include")" = "$$(echo "$(NDK)"/toolchains/llvm/prebuilt/*/sysroot/usr/include)" ]; then \
	  echo "Swift SDK already linked to NDK $(NDK_VERSION)"; \
	else \
	  ANDROID_NDK_HOME="$(NDK)" bash "$(SDK_BUNDLE)/scripts/setup-android-sdk.sh"; \
	fi
	@test -f "$(SDK_BUNDLE)/ndk-sysroot/usr/include/stdlib.h" || { echo "Swift SDK is not linked to the NDK"; exit 1; }
	@echo "Ready: build with Android Studio or ./gradlew :app:assembleDebug"