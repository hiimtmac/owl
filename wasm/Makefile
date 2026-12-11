# Owl's browser sender, built in Docker: a static HTML, JavaScript and Wasm site, served by an
# nginx image for the cluster. Needs Docker.
#
#   make build                # local image IMAGE:TAG (default ghcr.io/hiimtmac/owl-web:dev)
#   make serve                # build, then serve it on http://127.0.0.1:8080
#   make login                # once; GitHub CLI token with write:packages
#   make push TAG=0.1.0       # build for linux/amd64 and linux/arm64 and push
#   make dist DIST=/a/folder  # just the static files, for any other host
#
# push uses the buildx builder named BUILDER (multi-arch), as for hb.

.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

WASM_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
OWL_ROOT := $(abspath $(WASM_ROOT)/..)

CHART_VERSION ?= 0.1.0
CHART         := deploy/chart

DOCKER ?= docker
GH ?= gh
REGISTRY ?= ghcr.io
IMAGE ?= $(REGISTRY)/hiimtmac/owl-web
TAG ?= dev
BUILDER ?= multi-arch
PLATFORMS ?= linux/amd64,linux/arm64
# Links the pushed package to this repository on GHCR. A multi-arch push writes a manifest index, so
# the annotation belongs on the index, not only in each per-platform image config. Needs buildx
# --annotation (v0.20 or later); blank it with ANNOTATIONS= if yours is older.
ANNOTATIONS ?= --annotation index:org.opencontainers.image.source=https://github.com/hiimtmac/owl
DIST ?= $(WASM_ROOT)/dist
PORT ?= 8080

DOCKER_BUILD = $(DOCKER) buildx build -f $(WASM_ROOT)/deploy/Dockerfile

.PHONY: help build serve push dist chart-push

help:
	@awk -F':.*## ' '/^[a-z][a-z-]*:.*## / { printf "make %-6s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo
	@echo 'Variables: TAG (default dev), IMAGE ($(IMAGE)), BUILDER ($(BUILDER)), PLATFORMS, DIST, PORT'

build: ## Build the nginx image for this machine as IMAGE:TAG
	$(DOCKER_BUILD) --load -t $(IMAGE):$(TAG) $(OWL_ROOT)

serve: build ## Serve IMAGE:TAG on http://127.0.0.1:PORT (local testing)
	$(DOCKER) run --rm -p 127.0.0.1:$(PORT):8080 $(IMAGE):$(TAG)

push: ## Build IMAGE:TAG for PLATFORMS with BUILDER and push it (the Wasm is built once)
	$(DOCKER_BUILD) --builder $(BUILDER) --platform $(PLATFORMS) $(ANNOTATIONS) -t $(IMAGE):$(TAG) --push $(OWL_ROOT)

dist: ## Write only the static site to DIST (existing files are overwritten, not removed)
	$(DOCKER_BUILD) --target dist --output type=local,dest=$(DIST) $(OWL_ROOT)

chart-push:
	helm package $(CHART) --version $(CHART_VERSION) --app-version $(CHART_VERSION) -d .build
	helm push .build/owl-web-$(CHART_VERSION).tgz oci://ghcr.io/hiimtmac/charts