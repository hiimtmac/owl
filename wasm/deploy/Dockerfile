# The Owl browser sender, built entirely in Docker. Run from the Owl checkout (wasm/Makefile does this):
#   # the static site only, written to a directory
#   docker build -f wasm/deploy/Dockerfile \
#     --target dist --output type=local,dest=wasm/dist .
#   # the nginx image that serves it, for both cluster architectures
#   docker buildx build -f wasm/deploy/Dockerfile \
#     --platform linux/amd64,linux/arm64 -t ghcr.io/hiimtmac/owl-web:0.1.0 --push .
# The site is plain HTML, JavaScript and Wasm, so the build stages run once on the build host's
# own platform ($BUILDPLATFORM) and only the small nginx stage differs per architecture.

ARG SWIFT_VERSION=6.4.3

FROM --platform=$BUILDPLATFORM node:24-bookworm-slim AS node

FROM --platform=$BUILDPLATFORM swift:${SWIFT_VERSION}-noble AS build
ARG SWIFT_VERSION
ARG SWIFT_WASM_SDK_CHECKSUM=5f24408dc9737ce4cb23b7e3ed4306cabfa02cc02f22ab260b14579b955d4b12
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm
# The Wasm SDK must match the compiler exactly.
RUN swift sdk install \
	"https://download.swift.org/swift-${SWIFT_VERSION}-release/wasm-sdk/swift-${SWIFT_VERSION}-RELEASE/swift-${SWIFT_VERSION}-RELEASE_wasm.artifactbundle.tar.gz" \
	--checksum "$SWIFT_WASM_SDK_CHECKSUM"
WORKDIR /src/owl
# Resolve in a separate cached layer, keeping the local OwlKit package's relative path. The mirror
# maps the official swift-nio-ssl URL to the reviewed fork, so transitive dependencies use the same
# package. The browser WASI shim's lock file comes from the resolved
# swift-tailscale-browser checkout.
COPY shared/Package.* shared/
COPY wasm/Package.* wasm/
RUN swift package --package-path wasm --scratch-path wasm/.build config set-mirror \
		--original https://github.com/apple/swift-nio-ssl.git \
		--mirror https://github.com/hiimtmac/swift-nio-ssl.git \
	&& swift package --package-path wasm --scratch-path wasm/.build resolve \
	&& cp wasm/.build/checkouts/swift-tailscale-browser/Validation/WasmBrowser/package-lock.json /src/package-lock.json
COPY shared/Sources shared/Sources
COPY shared/Tests shared/Tests
COPY wasm/Sources wasm/Sources
# JavaScriptKit's PackageToJS plugin builds the module and its JavaScript; a plain `swift build`
# is not enough. Then install the pinned browser WASI shim.
RUN swift package --package-path wasm --scratch-path wasm/.build \
		--swift-sdk "swift-${SWIFT_VERSION}-RELEASE_wasm" \
		--disable-experimental-prebuilts -Xcxx -fno-exceptions \
		js -c release --no-optimize --default-platform browser --output /out/Package \
	&& cp /src/package-lock.json /out/Package/package-lock.json \
	&& npm ci --prefix /out/Package --ignore-scripts --no-audit --no-fund
COPY wasm/web/index.html wasm/web/config.js /dist/
COPY wasm/deploy/compress.mjs /src/
# Assemble the static site. Strip debug and name sections, and precompress the module for
# servers that send .br or .gz with Content-Encoding.
RUN mkdir -p /dist/Package \
	&& cp -R /out/Package/. /dist/Package/ \
	&& rm -f /dist/Package/package-lock.json /dist/Package/package.json \
	&& llvm-objcopy --strip-debug --remove-section=name /dist/Package/OwlWeb.wasm \
	&& node /src/compress.mjs /dist/Package/OwlWeb.wasm \
	&& ls -l /dist/Package/OwlWeb.wasm*

FROM scratch AS dist
COPY --from=build /dist/ /

# nginx-unprivileged runs as uid 101 on port 8080 and keeps its pid file in /tmp.
FROM nginxinc/nginx-unprivileged:1.27-alpine AS web
LABEL org.opencontainers.image.source="https://github.com/hiimtmac/owl"
COPY wasm/deploy/nginx.conf /etc/nginx/conf.d/default.conf
# config.js is the deployment's setting; Kubernetes mounts its own over this default.
COPY --from=build /dist/ /usr/share/nginx/html/
EXPOSE 8080
