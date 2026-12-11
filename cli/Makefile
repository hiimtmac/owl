# Release packaging for the owl CLI. Adapted from
# https://blog.hiimtmac.com/posts/packaging-swift-executables/.
#
#   make macos VERSION=1.0.0
#   make linux VERSION=1.0.0
#   make build VERSION=1.0.0      # both, serially
#
# Artifacts go to .build/distribution (override OUTPUT_DIRECTORY). macos needs macOS with Xcode;
# linux builds in Docker (docker/Dockerfile)

.DEFAULT_GOAL := help
.NOTPARALLEL:

CLI_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
OWL_ROOT := $(abspath $(CLI_ROOT)/..)

SWIFT ?= swift
DOCKER ?= docker
OUTPUT_DIRECTORY ?= .build/distribution
STAGING := .build/staging

# Signing and notarization settings for `make macos`; set them in the untracked local.mk
# (copy local.mk.example) or on the command line.
-include $(CLI_ROOT)/local.mk
PACKAGE_ID ?=
TEAM_NAME ?=
TEAM_ID ?=
NOTARY_PROFILE ?=
APPLICATION_IDENTITY ?= Developer ID Application: $(TEAM_NAME) ($(TEAM_ID))
INSTALLER_IDENTITY ?= Developer ID Installer: $(TEAM_NAME) ($(TEAM_ID))

UPX ?= 0

SWIFT_RELEASE := $(SWIFT) build -c release --force-resolved-versions --product owl
MACOS_ARCHS := --arch arm64 --arch x86_64
# Ask SwiftPM where it put the binary; the layout differs between build systems (swiftbuild uses
# .build/out/Products/Release, the old xcbuild path was .build/apple/Products/Release).
MACOS_BIN_PATH = $(shell $(SWIFT_RELEASE) $(MACOS_ARCHS) --show-bin-path)

# $(call stage,binary directory,destination): copy owl and the resource bundles SwiftPM emits
# beside it for dependencies.
define stage
rm -rf $(2) && mkdir -p $(2)
cp $(1)/owl $(2)/owl
for bundle in $(1)/*.bundle $(1)/*.resources; do \
	if [ -d "$$bundle" ]; then cp -RL "$$bundle" $(2)/; fi; \
done
endef

.PHONY: help test macos linux build check-version

help:
	@sed -n '4,10p' $(lastword $(MAKEFILE_LIST)) | sed 's/^# \{0,1\}//'

test:
	$(SWIFT) test

check-version:
	@: $(if $(VERSION),,$(error VERSION is not set, for example VERSION=1.0.0))
	@echo '$(VERSION)' | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' \
		|| { echo 'VERSION must have the form MAJOR.MINOR.PATCH.' >&2; exit 2; }
	@mkdir -p $(OUTPUT_DIRECTORY)

macos: check-version
	@: $(if $(filter Darwin,$(shell uname -s)),,$(error macos packaging requires macOS))
	@: $(if $(and $(PACKAGE_ID),$(TEAM_NAME),$(TEAM_ID),$(NOTARY_PROFILE)),,$(error set PACKAGE_ID, TEAM_NAME, TEAM_ID and NOTARY_PROFILE in cli/local.mk))
	@echo "Building macos..."
	$(SWIFT_RELEASE) $(MACOS_ARCHS)
	$(call stage,$(MACOS_BIN_PATH),$(STAGING)/macos)
	@echo "Stripping macos..."
	strip $(STAGING)/macos/owl
	@echo "Signing macos..."
	codesign --force --sign "$(APPLICATION_IDENTITY)" --options runtime --timestamp $(STAGING)/macos/owl
	codesign --verify --strict $(STAGING)/macos/owl
	@echo "Packaging macos..."
	pkgbuild --root $(STAGING)/macos --identifier $(PACKAGE_ID) --version $(VERSION) \
		--install-location /usr/local/bin --min-os-version 26.0 --compression latest \
		$(STAGING)/component.pkg
	productbuild --package $(STAGING)/component.pkg --identifier $(PACKAGE_ID) --version $(VERSION) \
		--sign "$(INSTALLER_IDENTITY)" $(OUTPUT_DIRECTORY)/owl-$(VERSION)-macos.pkg
	tar -czf $(OUTPUT_DIRECTORY)/owl-$(VERSION)-macos.tar.gz -C $(STAGING)/macos .
	rm -rf $(STAGING)/macos $(STAGING)/component.pkg
	@echo "Notarizing macos..."
	xcrun notarytool submit $(OUTPUT_DIRECTORY)/owl-$(VERSION)-macos.pkg --keychain-profile $(NOTARY_PROFILE) --wait
	xcrun stapler staple $(OUTPUT_DIRECTORY)/owl-$(VERSION)-macos.pkg
	xcrun stapler validate $(OUTPUT_DIRECTORY)/owl-$(VERSION)-macos.pkg

# Static musl archives for x86_64 and aarch64, cross-compiled in Docker.
linux: check-version
	$(DOCKER) build -f $(CLI_ROOT)/docker/Dockerfile \
		--build-arg VERSION=$(VERSION) --build-arg UPX=$(UPX) \
		--output type=local,dest=$(abspath $(OUTPUT_DIRECTORY)) $(OWL_ROOT)

build: macos linux
