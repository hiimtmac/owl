// SwiftKitCore, the Java half of swift-java, which swift-java does not yet publish. Its sources come
// from SwiftPM's checkout of the swift-java version pinned in Native/Package.resolved, so they
// always match the Swift half that :native builds. Upstream builds the same sources with Gradle
// (`:SwiftKitCore:publishToMavenLocal`); compiling them here needs no Maven repository.
plugins {
    `java-library`
}

val swiftPackage = rootProject.layout.projectDirectory.dir("Native")
val checkout = swiftPackage.dir(".build/checkouts/swift-java")
val swift = providers.gradleProperty("owl.swift")
    .orElse(providers.systemProperty("user.home").map { "$it/.swiftly/bin/swift" })

// swiftly selects the toolchain from Native/.swift-version.
val resolveSwiftPackage = tasks.register<Exec>("resolveSwiftPackage") {
    inputs.files(
        swiftPackage.file("Package.swift"),
        swiftPackage.file("Package.resolved"),
        swiftPackage.file(".swift-version"),
    )
    outputs.dir(checkout.dir("SwiftKitCore"))
    workingDir(swiftPackage)
    commandLine(swift.get(), "package", "resolve", "--force-resolved-versions")
}

sourceSets.main {
    java.srcDir(checkout.dir("SwiftKitCore/src/main/java"))
    resources.srcDir(checkout.dir("SwiftKitCore/src/main/resources"))
}

tasks.compileJava {
    dependsOn(resolveSwiftPackage)
    // As upstream. Its annotations reference JDK Flight Recorder metadata, which the JDK has
    // but Android's bootclasspath lacks, so this compiles against the JDK, not android.jar.
    options.release = 11
}
tasks.processResources { dependsOn(resolveSwiftPackage) }
tasks.jar { from(checkout.file("LICENSE.txt")) { into("META-INF") } }
