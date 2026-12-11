import java.io.ByteArrayOutputStream
import javax.inject.Inject

// Owl's Swift package in Native/ (the embedded node and its swift-java bridge), built for Android by
// SwiftPM with the swift.org toolchain named in Native/.swift-version and its Swift SDK for Android.
// `make setup` installs both and links the SDK to the NDK pinned as owl.ndkVersion.
plugins {
    alias(libs.plugins.android.library)
}

val swiftPackage = rootProject.layout.projectDirectory.dir("Native")
val swiftVersion = providers.fileContents(swiftPackage.file(".swift-version")).asText.map { it.trim() }
val home = providers.systemProperty("user.home")
val swift = providers.gradleProperty("owl.swift").orElse(home.map { "$it/.swiftly/bin/swift" })
val swiftSdks = providers.gradleProperty("owl.swiftSdks")
    .orElse(home.map { "$it/Library/org.swift.swiftpm/swift-sdks" })

android {
    namespace = "org.owl.app.swift"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    ndkVersion = providers.gradleProperty("owl.ndkVersion").get()
    // Must match the API level in SwiftAndroidBuild's triple.
    defaultConfig { minSdk = 28 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    // The generated Java API uses SwiftKitCore types.
    api(project(":swiftkit-core"))
}

/** Builds OwlJNI for one variant, then collects its generated Java and the native libraries it needs. */
abstract class SwiftAndroidBuild : DefaultTask() {
    @get:Inject abstract val exec: ExecOperations
    @get:Inject abstract val fileSystem: FileSystemOperations

    @get:InputFiles @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val packageFiles: ConfigurableFileCollection
    @get:Input abstract val configuration: Property<String>
    @get:Input abstract val swiftExecutable: Property<String>
    @get:Input abstract val ndkPath: Property<String>
    @get:Input abstract val swiftSdkBundlePath: Property<String>
    @get:Internal abstract val packageDirectory: DirectoryProperty
    @get:OutputDirectory abstract val javaOutput: DirectoryProperty
    @get:OutputDirectory abstract val jniLibsOutput: DirectoryProperty

    private val triple = "aarch64-unknown-linux-android28"
    private val abi = "arm64-v8a"
    // Android provides these public system libraries; every other DT_NEEDED library is bundled.
    private val androidSystem = setOf("libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so", "libz.so")

    // Swift Build finds the NDK through ANDROID_NDK_HOME; set here so no shell setup is needed.
    private fun swiftBuild(vararg arguments: String, output: ByteArrayOutputStream? = null) {
        exec.exec {
            workingDir(packageDirectory.get().asFile)
            environment("ANDROID_NDK_HOME", ndkPath.get())
            commandLine(swiftExecutable.get(), "build", "--configuration", configuration.get(),
                "--swift-sdk", triple, "--force-resolved-versions", *arguments)
            if (output != null) standardOutput = output
        }
    }

    @TaskAction
    fun build() {
        val swiftPackage = packageDirectory.get().asFile
        swiftBuild("--product", "OwlJNI")
        val binPath = ByteArrayOutputStream()
        swiftBuild("--show-bin-path", output = binPath)
        val bin = File(binPath.toString().trim())

        // jextract writes the Java API under the plugin outputs: <java root>/org/owl/app/swift/OwlJNI.java.
        val generated = swiftPackage.resolve(".build/plugins").walk().filter { it.name == "OwlJNI.java" }.toList()
        check(generated.size == 1) { "Expected exactly one generated OwlJNI.java, found $generated" }
        val javaRoot = generated.single().parentFile.parentFile.parentFile.parentFile.parentFile
        fileSystem.sync { from(javaRoot); into(javaOutput) }

        // Walk DT_NEEDED from the two libraries the generated Java loads. Debug and release need
        // different runtime libraries (libswiftSwiftOnoneSupport is debug-only).
        val prebuilt = File(ndkPath.get(), "toolchains/llvm/prebuilt").listFiles()?.singleOrNull()
            ?: throw GradleException("Expected one host directory under ${ndkPath.get()}/toolchains/llvm/prebuilt")
        val readelf = prebuilt.resolve("bin/llvm-readelf")
        val runtime = File(swiftSdkBundlePath.get(), "swift-android/swift-resources/usr/lib/swift-aarch64/android")
        val roots = listOf(bin, runtime, runtime.resolve("aarch64"), prebuilt.resolve("sysroot/usr/lib/aarch64-linux-android"))
        val libs = jniLibsOutput.get().asFile.resolve(abi)
        fileSystem.delete { delete(jniLibsOutput) }
        libs.mkdirs()
        val queue = ArrayDeque(listOf("libOwlJNI.so", "libSwiftJava.so"))
        val copied = sortedSetOf<String>()
        while (queue.isNotEmpty()) {
            val name = queue.removeFirst()
            if (name in copied || name in androidSystem) continue
            val library = roots.map { it.resolve(name) }.firstOrNull { it.isFile }
                ?: throw GradleException("Cannot locate required native library $name in $roots")
            library.copyTo(libs.resolve(name), overwrite = true)
            copied += name
            val dynamic = ByteArrayOutputStream()
            exec.exec {
                commandLine(readelf.path, "-d", library.path)
                standardOutput = dynamic
            }
            Regex("""\(NEEDED\).*\[(.*?)\]""").findAll(dynamic.toString()).forEach { queue += it.groupValues[1] }
        }
        logger.lifecycle("Staged ${copied.size} native libraries: ${copied.joinToString()}")
    }
}

androidComponents {
    onVariants { variant ->
        val task = tasks.register<SwiftAndroidBuild>("buildSwift${variant.name.replaceFirstChar { it.uppercase() }}") {
            packageFiles.from(
                swiftPackage.file("Package.swift"),
                swiftPackage.file("Package.resolved"),
                swiftPackage.file(".swift-version"),
                swiftPackage.dir("Sources"),
            )
            configuration.set(if (variant.buildType == "release") "release" else "debug")
            swiftExecutable.set(swift)
            ndkPath.set(sdkComponents.ndkDirectory.map { it.asFile.absolutePath })
            swiftSdkBundlePath.set(swiftSdks.zip(swiftVersion) { sdks, version ->
                "$sdks/swift-$version-RELEASE_android.artifactbundle"
            })
            packageDirectory.set(swiftPackage)
            javaOutput.set(layout.buildDirectory.dir("generated/swift/${variant.name}/java"))
            jniLibsOutput.set(layout.buildDirectory.dir("generated/swift/${variant.name}/jniLibs"))
        }
        variant.sources.java?.addGeneratedSourceDirectory(task, SwiftAndroidBuild::javaOutput)
        variant.sources.jniLibs?.addGeneratedSourceDirectory(task, SwiftAndroidBuild::jniLibsOutput)
    }
}
