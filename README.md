# Owl

Owl is a private notification gateway for people running remote coding agents. A Claude Code or Codex hook runs `owl`, a CLI with its own embedded tailnet node. The CLI authors a complete APNs payload; the Owl server identifies the caller through Tailscale and relays the payload to that person's registered devices through APNs or FCM. The iOS app registers each phone, and its notification service extension saves pushes into a history that lives only on that phone.

```text
iOS app (signed in as Taylor) ─ embedded node ─ HTTPS ─┐ registers its token
                                                       ├─ owl-server ─ SQLite (tokens, queued pushes)
owl CLI on a remote host (Taylor) ─ embedded node ─────┘ payload  └─ APNSwift → APNs → Taylor's phones
                                                                        └─ extension → SwiftData history
                                                        └─ FCM HTTP v1 → registered Android receivers
```

The server is a delivery gateway, not an archive: it keeps a payload only until every delivery is accepted by its push provider, fails or expires, then deletes it.

This directory implements it as a set of application packages.

| Directory            | Contents                                                                                                                                                                              |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`shared`](shared)   | `OwlCore`: request and response bodies, shared by all three clients. No dependencies                                                                                                  |
| [`hb`](hb)           | `owl-server`: Hummingbird API, SQLite store, APNs and FCM dispatcher, Dockerfile and Helm chart                                                                                       |
| [`cli`](cli)         | `owl`: login, status, logout, notify, plus `hook claude` and `hook codex`                                                                                                             |
| [`ios`](ios)         | The iOS 26 app and its notification service and content extensions as an Xcode 27 JSON project (`Owl.xcodeproj/project.xcproj`), plus `History`, the local SwiftData store they share |
| [`android`](android) | The Compose app, private Room inbox and embedded Swift node through generated JNI                                                                                                     |
| [`wasm`](wasm)       | `OwlWeb`: a sender-only browser page with its own ephemeral embedded node, built for Wasm as a static bundle                                                                          |

HB, CLI, shared, `wasm` and `ios/History` are SwiftPM packages; the app consumes `shared` and `History` as local packages. All of them use the repository's language settings: Swift 6, strict memory safety, `Lifetimes`, and the same upcoming features.

## 1. Tailnet

Use a dedicated tailnet for Owl, not your personal one. Enable MagicDNS and HTTPS certificates in it. Every Owl node is embedded, so phones and remote hosts never need the Tailscale app or `tailscaled` set to this tailnet.

Policy (validate it in the admin console before relying on it):

```jsonc
{
  "groups": { "group:owl-users": ["taylor@example.com", "morgan@example.com"] },
  "tagOwners": { "tag:owl-server": ["autogroup:admin"] },
  "grants": [
    {
      "src": ["group:owl-users"],
      "dst": ["tag:owl-server"],
      "ip": ["tcp:443"],
      "app": {
        "owl.example.com/cap/notifications": [
          { "actions": ["register", "send"], "recipient": "self" },
        ],
      },
    },
  ],
}
```

- No grant back toward clients is needed: like Go's `tailscaled`, the library admits the server's replies to connections a client opened. Earlier builds dropped them, so a policy from the first trial may still carry a `tag:owl-server` → `group:owl-users` return grant; it can be removed.

- Pick your own capability name and pass it to the server as `--capability`.
- Values combine additively. A value counts only if `recipient` is `"self"`. Unknown actions, malformed values and other recipients grant nothing.
- To keep remote hosts send-only, give them a narrower grant, for example `"actions": ["send"]` for a group of machines. Phones need `register`, and `send` for the app's test notification.
- The `history` action no longer exists. A grant that still lists it is harmless: unknown actions grant nothing. Remove it from your policy when convenient.
- Tagged callers are always rejected: a tagged node has no personal owner to notify.
- The server checks `whoIs` on every request, so policy changes take effect on the next request.

Create a **tagged** auth key for the server (`tag:owl-server`). It is used only for the first start; after that the node's identity lives on the volume.

## 2. Server (`hb`)

```sh
swift build --package-path hb -c release
hb/.build/release/owl \
  --state-directory /var/lib/owl \
  --auth-key-file /run/secrets/owl-authkey \
  --capability owl.example.com/cap/notifications \
  --apns-key-file AuthKey_ABC123.p8 --apns-key-id ABC123 --apns-team-id TEAM123 \
  --apns-topic com.example.owl
```

`--apns-dry-run` replaces the four APNs options. In that mode pushes are treated as accepted by APNs and never sent, which is useful for trying the CLI before you have keys.

What it does:

- Registers as `owl` (`--hostname`) with `tag:owl-server` (`--tag`). It then serves `https://owl.<tailnet>.ts.net` on the node's IPv4 and IPv6 addresses, using the library's managed Let's Encrypt certificate (`--dns-name` overrides the name).
- Certificate management can stop on a transient control error during its hourly recheck. The server then restarts certificate management and the listeners, with a backoff of 5 s doubling to 5 min. While that happens, readiness reports not-ready.
- `/livez` and `/readyz` are plain HTTP on the pod network (`--probe-host`, `--probe-port`, default `0.0.0.0:8081`). Liveness only means the process is running; Apple or control outages only affect readiness.
- State directory layout: `node/` holds the identity and enrollment marker, `certificates/` the ACME account, key and certificate, and `database/owl.sqlite` (WAL, `synchronous=FULL`) the data.

### API

| Endpoint                       | Action     | Behavior                                                                                                                                                                                                                                                               |
| ------------------------------ | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `GET /health`                  | none       | `ok`, without identity checks                                                                                                                                                                                                                                          |
| `GET /me`                      | any        | Caller, account ID (`<tailnet>/<userID>`), granted actions and installations                                                                                                                                                                                           |
| `PUT /installations/{uuid}`    | `register` | Upserts the caller's installation and its push token. Moves an installation that another user registered before (account switch) and removes any other installation holding the same provider and token; deliveries queued for a device that changed hands are dropped |
| `DELETE /installations/{uuid}` | `register` | Removes the installation and its queued deliveries only if the caller owns it; otherwise 404                                                                                                                                                                           |
| `POST /notifications`          | `send`     | Validates and queues a sender-authored payload for the caller's installations, or only those listed in `installationIDs`, then returns `202`. A request ID seen within the receipt window returns `200` with the original acceptance                                   |

There is no history or notification-detail endpoint; `GET /notifications` is a 404.

Errors are JSON: `{"error": "forbidden", "message": "…"}`. Validation errors name the field, never its value.

Ownership is the user ID scoped to the server's tailnet (`<tailnet>/<userID>`). The login name, hostname and anything in the request body are display data only.

#### `PUT /installations/{uuid}`

The body requires `provider` for every installation. An APNs registration includes its `environment`. An FCM registration uses a case-sensitive token and omits the environment. The optional `name` appears in `GET /me`, along with the provider.

```json
{
  "provider": "apns",
  "environment": "production",
  "token": "<hex token>",
  "name": "iPhone"
}
```

```json
{ "provider": "fcm", "token": "<FCM registration token>", "name": "Pixel" }
```

A server started without FCM settings rejects FCM registration with HTTP 400.

#### `POST /notifications`

```json
{
  "requestID": "3b0c…",
  "priority": 10,
  "collapseID": "build-api",
  "timeToLive": 3600,
  "payload": {
    "aps": {
      "alert": {
        "title": "Claude needs you",
        "subtitle": "api",
        "body": "Review the migration"
      },
      "sound": "default",
      "thread-id": "api",
      "interruption-level": "time-sensitive",
      "mutable-content": 1
    },
    "owl": {
      "v": 1,
      "id": "6f1d…",
      "sentAt": "2026-11-19T21:31:29.442Z",
      "account": "example.ts.net/1234",
      "server": "owl.example.ts.net",
      "url": "https://github.com/example/api/pull/7",
      "origin": {
        "machine": "build",
        "project": "api",
        "agent": "claude",
        "session": "s1"
      },
      "ssh": {
        "host": "build.example.ts.net",
        "user": "taylor",
        "port": 22,
        "tmuxSession": "agent"
      }
    },
    "com.example.custom": { "any": "JSON" }
  }
}
```

- `payload` is exactly what APNs receives. The server relays it without adding, removing or shortening anything: it decodes it strictly, re-encodes it with the same encoder its APNs clients use (sorted keys, unescaped slashes) and sends those bytes.
- `requestID` stays in the envelope and never reaches APNs. The CLI reuses it, and the payload, across retries.
- `aps` may contain `alert` (a string or `title`, `subtitle`, `body`, `launch-image` and the `*-loc-key`/`*-loc-args` keys), `badge`, `sound` (a name, or `{name, critical, volume}`), `thread-id`, `category`, `content-available`, `mutable-content`, `target-content-id`, `interruption-level`, `relevance-score` and `filter-criteria`. Anything else, including Live Activity keys, is rejected rather than dropped.
- The push type follows from `aps`: `alert` when there is an alert, badge or sound, otherwise `background` for `content-available`. Priority defaults to 10 for alerts and 5 for background pushes (10 is rejected for background). `timeToLive` is 1-86400 seconds (default 86400) and sets both `apns-expiration` and how long the server retries.
- `owl` (version 1) is required. Each `owl` field is validated (`id` like a request ID, `url` absolute http(s), origin and SSH fields at most 200 characters). `owl.account` must equal the caller's account (`403 accountMismatch`), and `owl.server` must equal the request's host (`403 serverMismatch`). These checks don't change the payload; the app relies on them to save only pushes meant for the account signed in on the phone.
- Other top-level keys are custom data, relayed as they are.
- The complete encoded payload must be at most 4,096 bytes, APNs's limit.
- `installationIDs` is optional and stays in the envelope. Omitted, as the CLI sends it, the notification goes to every installation of the caller. A list delivers only to those installations, using the IDs from `GET /me` (case-insensitive). It must hold 1-64 distinct UUIDs (`400 invalidRequest` otherwise), and every ID must be one of the caller's installations: an unknown ID or another account's installation is `400 unknownInstallation`, and the two are indistinguishable. A rejected request queues nothing and stores no receipt, so its request ID can be sent again.

#### Delivery and retention

- Each installation the caller holds gets a delivery row. The dispatcher submits each row to its installation’s provider.
- Temporary failures (429, 5xx, transport errors) retry after 5 s, doubling up to 15 min. A delivery fails permanently after 8 attempts or when its time to live ends. FCM can request a longer wait.
- `Unregistered`, `BadDeviceToken`, `DeviceTokenNotForTopic` and `ExpiredToken` **delete** the installation and its queued deliveries, so the token is never tried again. They don't delete a token the app has since replaced. The app registers again, with a fresh token, the next time it connects.
- Before each submission the server checks that the installation still exists and still belongs to the notification's owner when it claims the delivery. A provider can still deliver a push it already accepted, so receivers must check the account and server in the payload before saving or displaying it.
- **Content lifetime.** A finished delivery (accepted by the provider, permanently failed or expired) is deleted, and the payload is deleted with the last one. With no installations, nothing but the receipt is stored. SQLite runs with `secure_delete`, so deleted content is overwritten rather than left in free pages. Logs carry notification IDs, installation IDs and provider reasons, never payload content.
- **Request receipts.** Each acceptance leaves a content-free receipt (owner, request ID, notification ID, acceptance time and installation count) for **24 hours**. A retry within that window returns `200` with the original acceptance, even after the content is gone. The dispatcher deletes expired receipts on every pass, and each owner keeps at most the newest 10,000; an expired or evicted receipt makes the request ID new again. The CLI's own retries last at most `--timeout` (300 s), well inside the window.
- A submission interrupted by a crash or restart has an unknown outcome. It is submitted again, so it can show twice; Owl never claims exactly-once delivery. "Accepted" means the provider accepted the request, not that a phone received or displayed it. There is no client acknowledgment.
- Graceful shutdown stops the dispatcher; queued deliveries resume at the next start.

#### Database state

The original migration now creates provider-aware installations. Before starting a new build with a database created by an older Owl build, stop the server and remove `database/owl.sqlite` and its `-wal` and `-shm` files if present. This clears saved registrations, pending pushes and receipts while preserving the tailnet identity and certificates. Re-register each device with the updated client.

### FCM delivery

Start HB with both `--fcm-project-id PROJECT` and `--fcm-credentials-file /run/secrets/service-account.json`. The service account needs permission to send messages in the target Firebase project.

FCM sends an Android data message. Its `data.payload` string contains the full canonical JSON from `POST /notifications`. Decode it to read the alert in `aps.alert` and the notification ID, account, server, URL, origin and SSH context in `owl`. The receiver controls display and local storage. Immediate priority maps to FCM high priority, other priorities map to normal, and collapse ID maps to Android collapse key. The TTL is the remaining delivery lifetime in whole seconds. HB applies a 4,096-byte limit to the encoded FCM data object. An oversized Android delivery fails independently of APNs deliveries for the same notification.

FCM HTTP 429 and 5xx responses retry within the existing expiry and attempt limits. The dispatcher honors `Retry-After` and waits at least 60 seconds after HTTP 429. FCM `UNREGISTERED` retires the registration only if its provider and token still match.

### Standalone FCM client

HB contains an internal [`FCM` target](hb/Sources/FCM) for submitting FCM HTTP v1 data messages. The target has no dependency on the Owl server or its payload model. HB translates Owl notifications in its server adapter.

Construct one AsyncHTTPClient client with redirects disabled and reuse it for both Google OAuth and FCM. The code that creates the HTTP client manages its shutdown. Pass the service-account JSON as bytes from a secret file or mount, and grant the service account permission to send messages in the target Firebase project.

```swift
import AsyncHTTPClient
import FCM
import PlatformFoundation

let http = HTTPClient(configuration: .init(redirectConfiguration: .disallow))
let tokens = try ServiceAccountTokenProvider(credentialsJSON: credentialsJSON, httpClient: http)
let fcm = try FCMClient(projectID: projectID, httpClient: http) {
    try await tokens.accessToken()
}
let receipt = try await fcm.send(.init(
    token: registrationToken,
    data: ["title": "Owl test", "body": "Received an FCM data message"]
))
// Shut down the shared client when the caller finishes all requests.
try await http.shutdown()
```

The resource name indicates that FCM accepted the request. The test receiver must confirm delivery separately. Reuse the token provider for subsequent sends so they can share the OAuth cache. Other credential sources can supply an async access-token closure directly. Run the stubbed provider tests with `swift test --package-path hb --filter FCMTests` from the Owl checkout.

### Container and Helm

The image build uses Docker BuildKit with named build contexts.

```sh
# from the Owl checkout
make -C hb login                # once
make -C hb push TAG=0.1.0       # linux/amd64 + linux/arm64 via the multi-arch buildx builder

# Complete "Releases and private GHCR access" below first: namespace owl + ghcr-pull.
kubectl --namespace owl create secret generic owl-tailscale --from-file=authkey=./owl-authkey
kubectl --namespace owl create secret generic owl-apns --from-file=AuthKey.p8=./AuthKey_ABC123.p8
helm upgrade --install owl hb/deploy/helm/owl --namespace owl \
  --values hb/deploy/helm/cluster-values.example.yaml \
  --set image.tag=0.1.0 --set apns.keyID=ABC123 --set apns.teamID=TEAM123 \
  --set apns.topic=com.example.owl --set tailnet.capability=owl.example.com/cap/notifications
```

To enable FCM in Helm, create the credentials Secret and pass `--set fcm.projectID=PROJECT` to the upgrade command.

```sh
kubectl --namespace owl create secret generic owl-fcm --from-file=service-account.json=./service-account.json
```

The two-stage image follows [Hummingbird's template](https://github.com/hummingbird-project/template/blob/main/Dockerfile): a pinned Swift builder cross-compiles a fully static (musl) executable for each target architecture with the Static Linux SDK, so the multi-architecture build needs no emulation, and stages it with SwiftPM resources and the static backtracer when the SDK provides one; an Ubuntu runtime contains CA certificates and timezone data, runs as UID/GID 10001, and keeps application files read-only. The persistent state stays in `/var/lib/owl`. Owl uses the default allocator; the template's optional jemalloc substitution has not been adopted without measurements.

The chart runs one replica with `Recreate` updates on a `ReadWriteOnce` claim, which is kept on uninstall. It runs as a non-root user with a read-only root filesystem, uses your configured image pull secrets when needed, and defines liveness, readiness and startup probes. There is no Service: clients reach Owl over the tailnet. The auth-key Secret is optional after the first enrollment.

### Releases and private GHCR access

Run the commands below from the Owl checkout unless a command specifies another directory.

Release the components together with one Git tag, `vMAJOR.MINOR.PATCH`, from the same source commit. Strip the leading `v` for Docker tags and Helm versions:

| Artifact                                  | Location for `v0.1.0`                                                                                                 |
| ----------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| Server image (Linux amd64/arm64 manifest) | `ghcr.io/hiimtmac/owl-server:0.1.0`                                                                                   |
| Helm chart                                | `oci://ghcr.io/hiimtmac/charts/owl`, version `0.1.0`, appVersion `0.1.0`                                              |
| CLI installers and archives               | GitHub Release `v0.1.0`: macOS universal `.pkg`/`.tar.gz`, Linux x86_64 and aarch64 `.tar.gz`, plus SHA-256 checksums |

Keep the chart source in this repo, and publish its package to GHCR alongside the image. Chart `appVersion` supplies the default image tag; a cluster can override the image with an immutable digest. Keep storage class, pull-secret names and APNs/tailnet settings in your cluster configuration. The chart needs no cluster credentials to package. Actual secret material belongs in Kubernetes Secrets, never chart values.

A future release workflow in the standalone Owl repo can authenticate to GHCR with its built-in `GITHUB_TOKEN`, with `contents: read` and `packages: write` permissions. Use `contents: write` in the job that creates the GitHub Release and uploads CLI files. Link both GHCR packages to the Owl repository and keep their visibility private. If a package was created outside that workflow, grant the repository Actions access in its package settings. The Dockerfile already identifies the source repository through its OCI label. A Git tag alone does not publish these artifacts; automation must build, package and push them. No release workflow is enabled in the Owl checkout.

Helm supports [OCI registries](https://helm.sh/docs/topics/registries/), including GHCR. After authenticating with a publishing credential, a release job can run:

```sh
helm package hb/deploy/helm/owl --version 0.1.0 --app-version 0.1.0 \
  --destination /tmp/owl-chart
helm push /tmp/owl-chart/owl-0.1.0.tgz oci://ghcr.io/hiimtmac/charts
```

For manual installation, create a classic PAT with `read:packages` on an account that can read both private packages. The short-lived Actions token is not a cluster pull credential. Helm downloads the chart using workstation credentials; the Kubernetes kubelet downloads the image using a namespaced image-pull secret. They authenticate separately even when you use the same read-only PAT.

```sh
# Read the PAT without echoing it or placing it in shell history.
read -rs GHCR_READ_TOKEN
printf '%s' "$GHCR_READ_TOKEN" | helm registry login ghcr.io \
  --username hiimtmac --password-stdin

kubectl create namespace owl --dry-run=client -o yaml | kubectl apply -f -
# Isolated Docker config: no credential helper and no token on a command line.
(
  registry_config=$(mktemp -d)
  trap 'rm -rf "$registry_config"' EXIT
  printf '%s' "$GHCR_READ_TOKEN" | docker --config "$registry_config" login ghcr.io \
    --username hiimtmac --password-stdin
  kubectl --namespace owl create secret generic ghcr-pull \
    --type=kubernetes.io/dockerconfigjson \
    --from-file=.dockerconfigjson="$registry_config/config.json" \
    --dry-run=client -o yaml | kubectl apply -f -
)
unset GHCR_READ_TOKEN

# Copy/edit the example in your cluster repo; set APNs and tailnet fields and create
# the referenced owl-apns/owl-tailscale Secrets before installation.
cp hb/deploy/helm/cluster-values.example.yaml cluster-values.yaml
helm upgrade --install owl oci://ghcr.io/hiimtmac/charts/owl \
  --namespace owl --version 0.1.0 --values cluster-values.yaml
```

The example selects Longhorn and `imagePullSecrets: [{name: ghcr-pull}]`. The Secret must exist in the same namespace as Owl. On updates, select the new chart version; its appVersion selects the matching server image. When renewing the PAT, repeat both registry-login and pull-secret steps. These are manual publishing/deployment recipes; this review has not pushed packages or changed a cluster.

## 3. CLI (`cli`)

```sh
swift build --package-path cli -c release && cp cli/.build/release/owl ~/.local/bin/
owl login --server owl.example.ts.net      # prints a login link; opens a browser if there is one
owl status
owl notify --title "Claude needs you" --url https://github.com/org/repo/pull/7 "Review the migration"
echo "build finished" | owl notify
owl logout
```

- The identity is stored in `$XDG_DATA_HOME/owl/node-state.json` (owner-only) and the settings in `$XDG_CONFIG_HOME/owl/config.json`. `--server` and `OWL_SERVER` override the saved server. `login` and `status` also save the server's account ID for this machine; `notify` looks it up when it is missing and refreshes it once if the server reports a mismatch.
- On a headless host, use `owl login --auth-key-file key` with a personal, untagged auth key.
- Each command starts the node, does its work and shuts down. Concurrent invocations take turns through a file lock, because two processes must never run the same node identity.
- Exit codes: `2` means setup is needed (not logged in, no server), `3` the request was refused (by the server, or locally because the payload is invalid or too large), `4` temporary (unreachable, timed out, 5xx).

### Notify

`owl notify --help` lists every option. The CLI builds the complete APNs payload, checks it locally (schema and 4,096 bytes) and retries temporary failures with the same request ID, notification ID and payload until `--timeout` (20 s). It prints the notification ID.

- **Alert:** the message (arguments or standard input) is the body; `--title`, `--subtitle`, `--sound` (`default`, a bundled file or `none`), `--critical-sound`, `--interruption-level`, `--badge`, `--thread-id`, `--category`, `--relevance-score`, `--target-content-id`, `--filter-criteria`.
- **Payload:** `--payload FILE` (or `-` for standard input) supplies `aps` and custom keys to start from; `--custom KEY=JSON` adds a custom key (text that isn't JSON is sent as a string); `--silent` sends a background (`content-available`) push; `--[no-]mutable-content`.
- **Delivery:** `--priority immediate|normal|low`, `--collapse-id`, `--ttl SECONDS`.
- **Owl metadata:** `--url`, `--machine`, `--project`, `--agent`, `--session`, and SSH context with `--ssh-host`, `--ssh-user`, `--ssh-port` and `--tmux-session`, or `OWL_SSH_HOST`, `OWL_SSH_USER`, `OWL_SSH_PORT` and `OWL_TMUX_SESSION` (see [`hooks/owl-env.sh`](cli/hooks/owl-env.sh)).
- `--print-payload` prints the payload instead of sending it, using the saved account.

Without `--payload`, the payload is Owl's standard alert: default sound, `time-sensitive`, `mutable-content: 1` and `thread-id` set to the project or machine. With `--payload`, only the options you pass change the file's content. The file may not contain `owl`: that metadata always comes from the options and the account. A payload without `mutable-content` reaches the phone, but the Owl app can't save it to history; nor can it save `--silent` pushes. Those options exist for apps other than Owl that use the same server.

Explicit content that doesn't fit is rejected with its size. Hook messages are the exception: `hook claude` and `hook codex` shorten the body, then the subtitle and title, on whole characters with an ellipsis, keeping the URL, origin and SSH metadata intact.

### Distribute the CLI

The release commands follow [Packaging Swift Executables](https://blog.hiimtmac.com/posts/packaging-swift-executables/). Run from `cli`. The macOS command requires macOS with Xcode. The Linux command builds in Docker ([`cli/docker/Dockerfile`](cli/docker/Dockerfile)), so it needs only Docker and a `.netrc` with read access to the private `swift-tailscale*` repositories: Swift 6.4.3 and the matching Static Linux SDK are in the image, and both architectures cross-compile natively on any host.

```sh
make linux VERSION=1.0.0
make macos VERSION=1.0.0
# Both, serially:
make build VERSION=1.0.0
```

The macOS command uses these:

| Variable               | Meaning                                                                                                                                                                                                                                                                          |
| ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PACKAGE_ID`           | The installer's package identifier. Keep it stable across releases: macOS tracks installed packages by it                                                                                                                                                                        |
| `TEAM_NAME`, `TEAM_ID` | The Developer ID team as it appears in the certificates. They form `Developer ID Application: TEAM_NAME (TEAM_ID)` for the binary and `Developer ID Installer: …` for the package. Set `APPLICATION_IDENTITY` and `INSTALLER_IDENTITY` instead when the certificate names differ |
| `NOTARY_PROFILE`       | A notarytool keychain profile. Create it once from an App Store Connect API key with `xcrun notarytool store-credentials $NAME --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-uuid>`; credentials stay in the keychain, outside this repo                                  |

`security find-identity -v -p basic` lists the identities installed in your keychain.

Artifacts go to `cli/.build/distribution` (override `OUTPUT_DIRECTORY`). macOS produces a universal arm64/x86_64 binary, a signed/notarized/stapled `.pkg` installing to `/usr/local/bin`, and a `.tar.gz` of the signed binary and resources. The archive itself has no stapled notarization ticket; use the installer for offline Gatekeeper validation.

Linux produces one static-musl `.tar.gz` for each architecture, stripped. `UPX=1` optionally compresses the binaries after stripping; it is off by default. Both platforms collect SwiftPM resource bundles automatically; keep them next to `owl`. These commands create release artifacts; signing and notarization require validation on the release Mac.

### Agent hooks

- Claude Code: merge [`cli/hooks/claude-settings.json`](cli/hooks/claude-settings.json) into `~/.claude/settings.json`. `owl hook claude` reads the hook's JSON from standard input; it covers `Notification` (permission prompts and questions) and `Stop` (turn finished, with Claude's last message when the hook input has it). The idle reminder Claude sends a minute after a turn ends is skipped, since `Stop` already notified, so no matcher is needed.
- Codex: add [`cli/hooks/codex-config.toml`](cli/hooks/codex-config.toml) to `~/.codex/config.toml`. Codex appends its JSON as the last argument, and the turn ID becomes the request ID. Only `agent-turn-complete` notifies; the reply to Codex's thread-naming request (`{"title": …}`) is skipped.

Hook notification titles end with the project, such as `Claude finished - api`, and the subtitle is the machine. `owl mute` toggles them on this machine (`owl mute on` / `owl mute off` set the state) and prints the result; while muted, hooks exit 0 without sending, and `owl notify` still sends. `owl status` shows the state.

Hook commands give up after 15 s and exit 0 even on failure, so a broken notification path never blocks the agent; the reason goes to standard error. Pass `--strict` to get the real exit code.

## 4. iOS app (`ios`)

1. Edit [`ios/Config/Owl.xcconfig`](ios/Config/Owl.xcconfig): `OWL_SERVER_HOST`, `OWL_BUNDLE_IDENTIFIER` (the app's bundle ID, which must equal the server's `--apns-topic`; the extensions are `$(OWL_BUNDLE_IDENTIFIER).NotificationService` and `.NotificationContent`), `OWL_APP_GROUP` (defaults to `group.$(OWL_BUNDLE_IDENTIFIER)`) and `DEVELOPMENT_TEAM`. Alternatively, put them in an untracked `Owl.local.xcconfig` next to it.
2. Open `ios/Owl.xcodeproj` in Xcode 27.2 or later with the Swift 6.4 toolchain. Target iOS 26. The project has three targets: `Owl`, and `OwlNotificationService` and `OwlNotificationContent`, which `Owl` embeds.
3. In the Apple developer portal, enable Push Notifications (and Time Sensitive Notifications) for the app's bundle ID, and App Groups with `OWL_APP_GROUP` for **all three** bundle IDs. Create an APNs auth key (`.p8`) for the server.
4. Run on a phone or a simulator. Debug builds register sandbox tokens, which simulators on Apple silicon or T2 Macs (macOS 13+) receive from APNs; a key covering Sandbox is enough. Production tokens (TestFlight, App Store) need a physical phone.
5. Tap **Allow Notifications** on the Account tab. The app doesn't prompt on its own, and it registers its token with the server only after permission is granted.

Flow:

- **Sign in** opens the tailnet login in an in-app browser. The sheet closes on its own once control authorizes the node, because there's no OAuth-style callback. Device approval shows as a separate state.
- The identity is kept in the Keychain (this device only, after first unlock). It's saved when first created and whenever the node replaces its keys.
- The Account tab shows connection, notification permission and token registration as separate states, plus **Send Test Notification**, a server URL override and **Sign Out**.
- The node runs only while the app is in the foreground. Token registration retries whenever the app becomes active. Receiving pushes and viewing history don't need the tailnet.

### Local history

History is a SwiftData store (`History.store`) in the App Group container, shared by the app and its notification service extension, with CloudKit synchronization disabled. It is **best effort** and **per device**: there is no server copy, no backfill and no cross-device sync, a new installation starts empty, and APNs or extension failures can leave gaps.

- **Saving.** For each push with `mutable-content`, the extension parses the alert text and the `owl` metadata and saves them, then hands the content back unchanged. It needs no network, waits at most 5 seconds for the save, and always completes, even if saving fails. The app also saves a push it presents in the foreground or that the user taps, and on every activation it imports what Notification Center still holds. Saves are deduplicated on scope plus `owl.id`, with a unique constraint covering the app and extension writing at once; the first save wins.
- **Scope.** History belongs to the current sign-in: the server's host and the account ID from `/me`, kept in the App Group's defaults. A push is saved only if `owl.server` and `owl.account` match it, so a late push for a previous account or server is shown by iOS but never saved. Before the account is known (after a fresh install, before connecting), nothing is saved.
- **Sign-out** deletes all history and forgets the scope. **Changing servers** does the same, after unregistering from the previous server when connected. Each activation also deletes any entry outside the current scope, which removes a save that raced a sign-out.
- **Viewing.** The inbox and detail read only local storage: title, subtitle, body, URL, origin, SSH context (with a copyable `ssh … tmux new-session -A -s …` command), the sender's time, when the phone saved it, and how. The app reloads when it becomes active and when it presents a push, by which time the extension has already saved it.
- **Notification actions.** The service extension gives each push the category `owl`, `owl.link`, `owl.ssh` or `owl.link.ssh`, unless the sender set its own. Long-pressing the notification opens the content extension, which shows the title, subtitle, body and origin, with **Mark as Read** and, when the push carries them, **Open Link** and **Copy SSH Command**. Mark as Read saves the push to history, then removes it from Notification Center and recounts the badge, all without opening the app. Copy SSH Command copies in place, and Open Link opens the app, which opens the link.
- **Mark All as Read** is an App Shortcut (Siri, Spotlight, Shortcuts, the Action button) that does the same for every Owl notification, in the background. Home Screen quick actions always open the app, and opening the app already clears Notification Center, so Owl has none.
- **Deletion and retention.** Swipe to delete an entry, or **Clear** the inbox; both also remove the notifications from Notification Center so activation doesn't import them again. Each activation keeps the newest 500 entries from the last 30 days.

## 5. Browser sender (`wasm`)

A static page that sends like the CLI: each page load enrolls its own ephemeral, user-owned node through interactive Tailscale sign-in, keeps the node's keys in page memory only, and calls `GET /me` and `POST /notifications` through that node. It shows the signed-in account, lets you pick All devices or specific installations, and reports whether HB accepted the request. It works from a device whose own Tailscale client is on a different tailnet, because the page never uses it. HB stays private; only the page is public. Receiving notifications is out of scope.

Build, configuration and HTTPS deployment: [`wasm/README.md`](wasm/README.md).

## Local trial

Nothing is installed. [`hb/Makefile`](hb/Makefile) builds the server image and pushes it to GHCR; the root [`Makefile`](Makefile) builds the CLI and runs all the tests. `make help` in either directory lists its targets.

```sh
make -C hb build TAG=0.1.0          # ghcr.io/hiimtmac/owl-server:0.1.0
make -C hb login                    # once: GitHub CLI token with write:packages
make -C hb push TAG=0.1.0
make cli                            # prints the binary's path; run it from there
```

The release `.pkg` (below) is the only installer.

## Validation status

The first real trial (2026-11-16) ran the server image in Docker Desktop, the CLI and the app in an iOS simulator, all on one Apple silicon Mac against a dedicated tailnet: enrollment, managed certificate, CLI and app logins with device approval, token registration, and a push delivered through the APNs sandbox. That trial predates the payload relay and local history.

The relay and local-history change (2026-11-19) was checked on an Apple silicon Mac with Xcode 27.2, building serially:

| Piece         | Checked                                                                                                                                                                                                                                                                                                                                                                                                                                    | Not checked                                                                                                                                                                                                                                                                                                                                                                            |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `shared`      | 9 tests: APNs payload encoding, strict decoding of unsupported `aps`/`owl` fields, custom JSON round trips, the 4,096-byte limit including custom keys, shortening that keeps metadata, push type and priority rules                                                                                                                                                                                                                       | —                                                                                                                                                                                                                                                                                                                                                                                      |
| `hb`          | 34 tests on macOS: receipts deduplicating retries after content deletion, receipt expiry and per-owner bound, content deletion on accepted/failed/expired/retired/unregistered/reassigned deliveries, no-installation acceptance, token-invalid installation deletion, relayed bytes and APNs headers, account and server checks, field-naming validation errors, removed history routes, authorization, concurrency and graceful shutdown | Linux run of the new suite, real APNs, Helm on a cluster                                                                                                                                                                                                                                                                                                                               |
| `cli`         | 18 tests: hook payloads and shortening, oversized explicit content, payload templates with flag overrides and the reserved `owl` key, background drafts, identical bodies across retries, account lookup and one-time refresh. Smoke runs of `--print-payload`, `--silent`, a rejected `aps` key and an oversized message                                                                                                                  | requests against a live server, static Linux SDK and macOS universal builds                                                                                                                                                                                                                                                                                                            |
| `ios/History` | 6 tests on macOS: userInfo parsing, deduplication across two containers on one store file, scope isolation, sign-out cleanup, ordering, deletion and retention, scope persistence                                                                                                                                                                                                                                                          | —                                                                                                                                                                                                                                                                                                                                                                                      |
| `ios`         | Simulator build of the app and embedded extension (App Group entitlements on both, extension registered with the system). iOS 26 simulator: notification permission, `simctl push` display, import from Notification Center on activation saving only the in-scope push with URL, origin and SSH, foreground save, inbox and detail from local storage, Clear, and Clear surviving relaunch                                                | **The extension itself:** `simctl push` does not run service extensions, so its save path is checked only by the shared store tests and the build. Still unchecked: physical phones, production tokens, App Group provisioning with a real team, tap-to-open, sign-in to set the scope (the test set it in the App Group defaults directly), and sign-out and server changes in the UI |

Owl's closeout uses ordinary builds and functional tests. Sanitizer acceptance belongs to the underlying libraries; no Owl sanitizer runs were part of this change.
