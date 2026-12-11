import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose)
    alias(libs.plugins.ksp)
    alias(libs.plugins.google.services) apply false
}

val owl = Properties().apply {
    rootProject.file("Owl.properties").reader().use { load(it) }
    val local = rootProject.layout.projectDirectory.file("Owl.local.properties")
    providers.fileContents(local).asText.orNull?.reader()?.use { load(it) }
}
val appId = providers.gradleProperty("owl.applicationId").orElse(owl.getProperty("owl.applicationId")).get()
val serverHost = providers.gradleProperty("owl.serverHost").orElse(owl.getProperty("owl.serverHost")).get()
require(Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+").matches(appId))
require(Regex("[A-Za-z0-9.-]+").matches(serverHost))
if (file("google-services.json").isFile) apply(plugin = "com.google.gms.google-services")

android {
    namespace = "org.owl.app"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    defaultConfig {
        applicationId = appId
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk { abiFilters += "arm64-v8a" }
        buildConfigField("String", "OWL_SERVER_HOST", "\"$serverHost\"")
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildTypes {
        getByName("release") {
            // SwiftKitCore 0.7.0 annotations reference jdk.jfr metadata absent on Android.
            // Keep release packaging usable until upstream removes it; do not suppress R8 errors.
            isMinifyEnabled = false
        }
    }
    packaging { jniLibs.keepDebugSymbols += "**/*.so" }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":owl-native"))
    implementation(platform(libs.compose.bom))
    implementation(libs.material3)
    implementation(libs.material.icons)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.runtime)
    implementation(libs.lifecycle.compose)
    implementation(libs.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.room.runtime)
    implementation(libs.room.ktx)
    ksp(libs.room.compiler)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.messaging)
    androidTestImplementation(libs.android.junit)
    androidTestImplementation(libs.android.runner)
}
