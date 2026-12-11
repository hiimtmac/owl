# Owl Android third-party notices

The Swift and Java runtime/generator come from [swiftlang/swift-java 0.7.0](https://github.com/swiftlang/swift-java/tree/e673bb0dcd35a7a65719899da1ed336d7204d811) (commit `e673bb0dcd35a7a65719899da1ed336d7204d811`). They are fetched as unchanged external sources, rather than vendored. Copyright Apple Inc. and the Swift project authors; Apache License 2.0 with Runtime Library Exception, reproduced in [licenses/swift-java-LICENSE.txt](licenses/swift-java-LICENSE.txt).

The Gradle wrapper scripts and JAR were copied unchanged from that same checkout. The scripts retain their upstream Gradle/Apache 2.0 notices. The wrapper configuration selects Gradle 9.6.0. Gradle is licensed under Apache License 2.0; see [Gradle's license](https://github.com/gradle/gradle/blob/v9.6.0/LICENSE).

The app also uses AndroidX/Compose, Room, Firebase Messaging, Kotlin coroutines and OkHttp under Apache License 2.0. Their coordinates and exact direct versions are in [the Gradle version catalog](gradle/libs.versions.toml). Swift transitive dependencies retain their original licenses in the resolved checkouts; the existing networking library's notices are in [the repository notices](https://github.com/hiimtmac/swift-tailscale/blob/main/THIRD-PARTY-NOTICES.md).
