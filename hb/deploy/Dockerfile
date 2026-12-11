# Adapted from https://github.com/hummingbird-project/template/blob/main/Dockerfile.
# Run from Owl  (hb/Makefile does this):
#   docker buildx build --builder multi-arch --platform linux/amd64,linux/arm64 \
#     -f hb/deploy/Dockerfile -t ghcr.io/hiimtmac/owl-server:0.1.0 --push .
#
# The build stage always runs on the build host's own platform ($BUILDPLATFORM), so nothing runs
# under emulation (SwiftPM crashes under QEMU):
#   - amd64: cross-compiled with the Static Linux SDK (musl), a fully static executable.
#   - arm64: built natively against glibc with the Swift standard library static. Requires an
#     arm64 build host. Not the Static Linux SDK: its prebuilt aarch64 mimalloc uses ARMv8.1 LSE
#     atomics (ldaddal) and dies with SIGILL at startup on ARMv8.0 CPUs like the Raspberry Pi 4.

ARG SWIFT_VERSION=6.4.3

FROM --platform=$BUILDPLATFORM swift:${SWIFT_VERSION}-noble AS build
ARG SWIFT_VERSION
ARG SWIFT_STATIC_SDK_CHECKSUM=529e6982974de78793c8348c1459105a772f54b464a51edf074e5b9c4bfe7c73
# Only the amd64 build uses it. The SDK must match the compiler exactly.
RUN swift sdk install \
		"https://download.swift.org/swift-${SWIFT_VERSION}-release/static-sdk/swift-${SWIFT_VERSION}-RELEASE/swift-${SWIFT_VERSION}-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz" \
		--checksum "$SWIFT_STATIC_SDK_CHECKSUM"
WORKDIR /src/owl
# Resolve in a separate cached layer, retaining the local OwlKit package's relative path.
COPY shared/Package.* shared/
COPY hb/Package.* hb/
RUN swift package --package-path hb --force-resolved-versions resolve
COPY shared/Sources shared/Sources
COPY shared/Tests shared/Tests
COPY hb/Sources hb/Sources
COPY hb/Tests hb/Tests
# Set by buildx: the target (amd64 or arm64) and the host running this stage.
ARG TARGETARCH
ARG BUILDARCH
# Stage the executable, SwiftPM resources and a static backtracer for the target.
RUN case "$TARGETARCH" in \
				amd64) set -- --swift-sdk x86_64-swift-linux-musl \
								&& backtracer="$(find -L "$HOME/.swiftpm/swift-sdks" -path '*x86_64*' -name swift-backtrace-static -type f | head -n 1)" ;; \
				arm64) [ "$BUILDARCH" = arm64 ] || { echo "arm64 must be built on an arm64 host (glibc, no cross SDK)" >&2; exit 1; } \
								&& set -- --static-swift-stdlib \
								&& backtracer=/usr/libexec/swift/linux/swift-backtrace-static ;; \
				*) echo "Unsupported TARGETARCH $TARGETARCH" >&2; exit 1 ;; \
		esac \
		&& swift build --package-path hb -c release --force-resolved-versions --product owl "$@" \
		&& bin="$(swift build --package-path hb -c release --force-resolved-versions "$@" --show-bin-path)" \
		&& { test -f "$bin/owl" || { echo "swift build produced no $bin/owl" >&2; exit 1; }; } \
		&& install -D "$bin/owl" /out/owl-server \
		&& find -L "$bin" -name '*.resources' -prune -exec cp -Ra '{}' /out/ ';' \
		&& if [ -f "$backtracer" ]; then cp "$backtracer" /out/swift-backtrace-static; else echo "No static backtracer for $TARGETARCH" >&2; fi \
		&& chmod -R a-w /out

FROM ubuntu:noble AS runtime
LABEL org.opencontainers.image.source="https://github.com/hiimtmac/owl"
# amd64 is fully static; arm64 links glibc from this base (Swift runtime is static). Add libcurl4 /
# libxml2 if the binary ever imports FoundationNetworking / FoundationXML.
RUN export DEBIAN_FRONTEND=noninteractive \
		&& apt-get update \
		&& apt-get install -y --no-install-recommends ca-certificates tzdata \
		&& rm -rf /var/lib/apt/lists/* \
		&& groupadd --system --gid 10001 owl \
		&& useradd --system --uid 10001 --gid owl --home-dir /var/lib/owl owl \
		&& install -d -o owl -g owl -m 0700 /var/lib/owl
WORKDIR /app
COPY --from=build /out/ /app/
ENV SWIFT_BACKTRACE=enable=yes,sanitize=yes,threads=all,images=all,interactive=no,swift-backtrace=/app/swift-backtrace-static
USER 10001:10001
VOLUME /var/lib/owl
EXPOSE 8081
ENTRYPOINT ["/app/owl-server"]