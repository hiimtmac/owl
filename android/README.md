# Owl for Android

Owl uses an embedded Swift Tailscale node for private HTTPS and Firebase Cloud
Messaging for background pushes. The Compose app signs in through a browser,
registers its FCM token with HB, and stores incoming messages in a Room inbox.
The native node only runs while the app is in the foreground. Firebase can
deliver an Android data message while the node is stopped.

## Local app identity

`Owl.properties` contains public example defaults. Create
`Owl.local.properties` next to it for your deployment:

```properties
owl.applicationId=com.example.owl
owl.serverHost=owl.example.ts.net
```

Set an application ID you control and your HB server's MagicDNS hostname.
Gradle also accepts `-Powl.applicationId=...` and `-Powl.serverHost=...`.
The Java/Kotlin namespace and generated JNI package stay fixed across deployments.

Register the chosen application ID in Firebase and save that Android app's
configuration to `app/google-services.json`. Firebase is optional at build time
and the app reports when push setup is missing. Keep the Firebase service-account
key on HB only. The local properties file, Firebase client configuration and
signing keystores are ignored by Git. Supply your own release signing separately.

## Build and run

The baseline is arm64 Android API 31+, with compile and target SDK 36.

The Swift side is one SwiftPM package in `Native/`: the embedded node
(`OwlNative`) and its swift-java JNI bridge (`OwlJNI`). Gradle builds it with
the app. The `:owl-native` module runs `swift build` for Android with the
swift.org toolchain named in `Native/.swift-version` and its Swift SDK for
Android. It then packages the generated Java API with `libOwlJNI.so`,
`libSwiftJava.so` and the Swift runtime libraries they need. `:swiftkit-core`
compiles SwiftKitCore, swift-java's Java runtime, from SwiftPM's checkout of the
pinned swift-java, so the Java and Swift halves always match. Everything builds
natively on the Mac.

### One-time setup

1. Android Studio with the Android SDK (platform 36). Open `android/` once so it
   writes `local.properties`.
2. NDK `30.0.16248370`, the `owl.ndkVersion` in `gradle.properties`: SDK
   Manager > SDK Tools > Show Package Details > NDK (Side by side).
3. [swiftly](https://www.swift.org/install/macos/), the swift.org toolchain
   manager. Xcode's Swift cannot use the Swift SDK for Android.

   ```sh
   curl -O https://download.swift.org/swiftly/darwin/swiftly.pkg
   installer -pkg swiftly.pkg -target CurrentUserHomeDirectory
   ~/.swiftly/bin/swiftly init
   ```

4. From `android/`, install the pinned Swift toolchain and Swift SDK for
   Android, and link the SDK to the NDK. This is safe to rerun; rerun it after
   changing `Native/.swift-version` or `owl.ndkVersion`.

   ```sh
   make setup
   ```

Gradle provisions its own JDK (`gradle/gradle-daemon-jvm.properties`). The Gradle properties
`owl.swift` and `owl.swiftSdks` override the default `swift` and Swift SDK locations.

### Build

Open `android/` in Android Studio and run the app, or use the wrapper:

```sh
./gradlew :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
./gradlew :app:assembleDebugAndroidTest :app:lintDebug   # instrumentation APK and lint
```

The first build compiles the Swift dependencies, which takes a few minutes;
later builds recompile only what changed in `Native/`.

Start [HB with FCM enabled](../README.md#fcm-delivery). On an arm64 phone or a
Google Play-enabled arm64 emulator, open Owl, connect, and finish Tailscale
authorization in the browser. Wait for push registration, grant notification
permission, and use **Send test**. Background Owl and send another notification
from the CLI. The receiver commits a matching `data.payload` to Room before it
posts a tray notification. Its account and server checks protect against
previous-account pushes. A repeated notification ID for the same scope produces
one inbox item. Android notification permissions control tray presentation.

Each tray notification has **Mark as read**, plus **Open link** and **Copy SSH
command** when the push carries them. Long-pressing the launcher icon offers
**Mark all as read**, which clears every Owl alert, and with them the badge,
without showing the app. That shortcut is published the first time Owl opens.
