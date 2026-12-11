# Static Linux release archives of the owl CLI, for x86_64 and aarch64, built in Docker and
# exported to a directory; no container is run. cli/Makefile's `make linux` runs:
#   docker build -f cli/docker/Dockerfile \
#     --build-arg VERSION=1.0.0 --output type=local,dest=cli/.build/distribution .
# Both architectures cross-compile with the Static Linux SDK (musl), so the build runs natively on
# any host and the binaries run on any Linux distribution.

ARG SWIFT_VERSION=6.4.3

FROM swift:${SWIFT_VERSION}-noble AS build
ARG SWIFT_VERSION
ARG SWIFT_STATIC_SDK_CHECKSUM=529e6982974de78793c8348c1459105a772f54b464a51edf074e5b9c4bfe7c73
# The SDK must match the compiler exactly.
RUN swift sdk install \
	"https://download.swift.org/swift-${SWIFT_VERSION}-release/static-sdk/swift-${SWIFT_VERSION}-RELEASE/swift-${SWIFT_VERSION}-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz" \
	--checksum "$SWIFT_STATIC_SDK_CHECKSUM"
# UPX=1 compresses the stripped binaries.
ARG UPX=0
RUN if [ "$UPX" = 1 ]; then \
		export DEBIAN_FRONTEND=noninteractive \
		&& apt-get update && apt-get install -y --no-install-recommends upx-ucl \
		&& rm -rf /var/lib/apt/lists/*; \
	fi
WORKDIR /src/owl
# Resolve in a separate cached layer, keeping the local OwlKit package's relative path.
COPY shared/Package.* shared/
COPY cli/Package.* cli/
RUN swift package --package-path cli --force-resolved-versions resolve
COPY shared/Sources shared/Sources
COPY shared/Tests shared/Tests
COPY cli/Sources cli/Sources
COPY cli/Tests cli/Tests
# Stage each architecture's binary, stripped (llvm-objcopy handles both), with the resource
# bundles SwiftPM emits beside it for dependencies.
RUN for arch in x86_64 aarch64; do \
		swift build --package-path cli -c release --force-resolved-versions --product owl \
			--swift-sdk "$arch-swift-linux-musl" \
		&& bin="$(swift build --package-path cli -c release --force-resolved-versions \
			--swift-sdk "$arch-swift-linux-musl" --show-bin-path)" \
		&& { test -f "$bin/owl" || { echo "swift build produced no $bin/owl" >&2; exit 1; }; } \
		&& mkdir -p "/stage/$arch" \
		&& cp "$bin/owl" "/stage/$arch/owl" \
		&& llvm-objcopy --strip-all "/stage/$arch/owl" \
		&& if [ "$UPX" = 1 ]; then upx "/stage/$arch/owl"; fi \
		&& for bundle in "$bin"/*.resources; do \
			if [ -d "$bundle" ]; then cp -RL "$bundle" "/stage/$arch/"; fi; \
		done \
		|| exit 1; \
	done
# Only this step reruns when just the version changes.
ARG VERSION
RUN test -n "$VERSION" || { echo 'Pass --build-arg VERSION=MAJOR.MINOR.PATCH' >&2; exit 2; } \
	&& mkdir /out \
	&& for arch in x86_64 aarch64; do \
		tar -czf "/out/owl-$VERSION-linux-$arch.tar.gz" -C "/stage/$arch" . || exit 1; \
	done \
	&& ls -l /out

FROM scratch AS linux
COPY --from=build /out/ /
