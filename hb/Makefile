# Builds and publishes the Owl server image. Run from hb/, or with `make -C hb <target>`.
#
# The build uses the Owl checkout as the context.
#
#   make build TAG=0.1.0     # local image for this machine, to try it
#   make login               # once; GitHub CLI token with write:packages
#   make push TAG=0.1.0      # build for linux/amd64 and linux/arm64 and push
#
# push uses the buildx builder named BUILDER (multi-arch), created once with:
#   docker buildx create --name multi-arch --driver docker-container

.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

HB_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
OWL_ROOT := $(abspath $(HB_ROOT)/..)

CHART_VERSION ?= 0.1.0
CHART         := deploy/chart

DOCKER ?= docker
GH ?= gh
REGISTRY ?= ghcr.io
IMAGE ?= $(REGISTRY)/hiimtmac/owl-server
TAG ?= dev
BUILDER ?= multi-arch
PLATFORMS ?= linux/amd64,linux/arm64
# Links the pushed package to this repository on GHCR. A multi-arch push writes a manifest index, so
# the annotation belongs on the index, not only in each per-platform image config. Needs buildx
# --annotation (v0.20 or later); blank it with ANNOTATIONS= if yours is older.
ANNOTATIONS ?= --annotation index:org.opencontainers.image.source=https://github.com/hiimtmac/owl

DOCKER_BUILD = $(DOCKER) buildx build -f $(HB_ROOT)/deploy/Dockerfile

.PHONY: help build push chart-push

help:
	@awk -F':.*## ' '/^[a-z][a-z-]*:.*## / { printf "make %-6s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo
	@echo 'Variables: TAG (default dev), IMAGE ($(IMAGE)), BUILDER ($(BUILDER)), PLATFORMS ($(PLATFORMS)),'

build: ## Build the server image for this machine as IMAGE:TAG
	$(DOCKER_BUILD) --load -t $(IMAGE):$(TAG) $(OWL_ROOT)

push: ## Build IMAGE:TAG for PLATFORMS with BUILDER and push it (run login first)
	$(DOCKER_BUILD) --builder $(BUILDER) --platform $(PLATFORMS) $(ANNOTATIONS) -t $(IMAGE):$(TAG) --push $(OWL_ROOT)

chart-push:
	helm package $(CHART) --version $(CHART_VERSION) --app-version $(CHART_VERSION) -d .build
	helm push .build/owl-server-$(CHART_VERSION).tgz oci://ghcr.io/hiimtmac/charts