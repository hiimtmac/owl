# Owl browser sender (`wasm`)

`OwlWeb` is a sender-only Owl client that runs in a browser tab. It behaves like another copy of the CLI:

1. The page loads as public static content. Nothing is enrolled yet.
2. **Sign in** starts an embedded Tailscale node in the page (Swift on Wasm, [`swift-tailscale-browser`](https://github.com/hiimtmac/swift-tailscale-browser)). It registers as an **ephemeral** node and control replies with an interactive sign-in link. Sign in as your Owl user on the Owl tailnet, return, and choose **Continue**.
3. The page calls HB's `GET /me` through that node and shows your account and registered installations.
4. Compose a title and message, choose **All devices** (the default) or specific devices, and **Send**. The page posts the same `POST /notifications` body the CLI sends, adding `installationIDs` only when you picked devices. It then shows whether HB accepted the request or which error it returned.

Every HB request goes through the page's own node, over Tailscale's relays, with TLS to HB inside Swift. HB stays private and API-only. The browser's network and any Tailscale client installed on the device are not involved, so the page also works on a machine whose own Tailscale client is on a different tailnet.

The node's identity is held by `MemoryBrowserIdentityStorage`: its keys live only in the page's memory and nothing is written to `localStorage`. A reload or a new tab enrolls a new node, and **Sign out** forgets the keys. Because the node is ephemeral, control removes abandoned nodes after a period of inactivity. Signing in again on every visit is intentional.

Receiving notifications, SSE and browser push are out of scope.

## Tailnet policy

The browser node belongs to the user who signs in, so the existing grant covers it: members of `group:owl-users` reach `tag:owl-server` with the `send` action (see [Tailnet](../README.md#1-tailnet)). For a browser that should only send, the README's narrower `"actions": ["send"]` grant works too. No grant back to the browser is needed.

## Configure

`web/config.js` sets `globalThis.owlConfig`, which the app reads at startup. Change it without rebuilding:

| Key          | Meaning                                                                                                                                                   |
| ------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `server`     | HB's MagicDNS name, for example `owl.example.ts.net`. HB requires `owl.server` to equal this name                                                         |
| `controlURL` | Empty for Tailscale. A self-hosted control server must send CORS headers for the page's origin and serve browser-trusted HTTPS/WSS for control and relays |
| `hostname`   | Hostname of each browser node (default `owl-web`)                                                                                                         |

The server field on the page starts with `server` and can be edited before signing in, which is useful for testing against another HB.

## Build

Everything builds in Docker from [`deploy/Dockerfile`](deploy/Dockerfile): Swift 6.4.3 with the matching Wasm SDK (from swift.org, checksum-pinned) and Node.

```sh
cd wasm
make build                    # nginx image ghcr.io/hiimtmac/owl-web:dev for this machine
make serve                    # build it and serve it on http://127.0.0.1:8080
make dist DIST=/some/folder   # only the static site, for any other host (default wasm/dist)
```

The build:

1. Maps the official `swift-nio-ssl` URL to the reviewed fork (`swift package config set-mirror`) and resolves packages in a cached layer.
2. Builds with JavaScriptKit's `PackageToJS` plugin (`swift package … js`). An ordinary `swift build` is not enough.
3. Installs the pinned browser WASI shim with `npm ci`, using the lockfile from `swift-tailscale-browser/Validation/WasmBrowser`.
4. Assembles the site: `index.html`, `config.js` and `Package/`.
5. Strips debug sections with `llvm-objcopy`, and writes `OwlWeb.wasm.br` and `OwlWeb.wasm.gz` next to the module.

The image copies that site into nginx; `make dist` exports it with `docker build --output` instead, overwriting files in `DIST` but not deleting old ones. The Swift and Node stages run on the build host's own platform, so a multi-architecture image builds the Wasm only once.

The NIO revision and the `swift-nio-ssl` fork in `Package.swift` match [`swift-tailscale-examples/wasm`](https://github.com/hiimtmac/swift-tailscale-examples/tree/main/wasm). Change them together.

The site is plain HTML, JavaScript and Wasm, independent of the build host's OS and CPU. `make serve` runs the same nginx image you deploy, on loopback with the correct `application/wasm` type. `127.0.0.1` is a secure context, which Web Locks need.

## Deploy over HTTPS

Any static host works if it serves `.wasm` as `application/wasm` over HTTPS. The page needs a secure context. [`deploy/`](deploy) has the nginx image and a Helm chart for ingress-nginx with cert-manager:

```sh
make login                    # once, as for hb (publishing only)
make push TAG=0.1.0           # ghcr.io/hiimtmac/owl-web:0.1.0, linux/amd64 + linux/arm64
helm upgrade --install owl-web oci://ghcr.io/hiimtmac/charts/owl-web --version 0.1.0 \
  --namespace owl --create-namespace \
  --set owl.server=owl.example.ts.net \
  --set ingress.enabled=true --set ingress.className=nginx --set ingress.host=owl.example.com \
  --set ingress.tlsSecretName=owl-web-tls \
  --set-json 'ingress.annotations={"cert-manager.io/cluster-issuer":"letsencrypt"}'
```

- [`deploy/nginx.conf`](deploy/nginx.conf) declares `application/wasm`. It serves the precompressed `.gz` with `gzip_static`, or `.br` with `brotli_static` if `ngx_brotli` is installed, keeping the `application/wasm` type. It revalidates every file, since names are not content-hashed, and sets basic security headers. It also documents a Content-Security-Policy to enable after you verify it in a browser.
- [`deploy/Dockerfile`](deploy/Dockerfile) builds the site, then serves it with `nginx-unprivileged`, which runs as uid 101 on port 8080 and works with a read-only root filesystem.
- [`deploy/chart`](deploy/chart) contains:
  - a ConfigMap whose `config.js` is mounted over the image's default, so changing HB's name needs no rebuild;
  - a Deployment and a Service;
  - an optional Ingress (`ingress.enabled`) with your class, annotations such as `cert-manager.io/cluster-issuer`, host and TLS secret. See [`deploy/chart/values.yaml`](deploy/chart/values.yaml).

The page is the only public piece. HB keeps its tailnet-only listener, and the page does not need HB to be reachable from the cluster or the internet.

## Acceptance

Run these by hand. They need a real Owl tailnet and devices:

1. From a device whose Tailscale client is on another tailnet (or has none), open the HTTPS page, sign in and confirm `/me` shows the expected Owl account and devices.
2. Select one device and send. Only that device should receive the notification. Then send to All devices and check that every device receives it.
3. An invalid target (covered by HB's `installationIDs` route test) queues nothing, and a CLI `owl notify` without targets still reaches every device.
4. Reload the page and sign in again. The tailnet admin console shows a new ephemeral `owl-web` node, and the old one is removed after inactivity.
