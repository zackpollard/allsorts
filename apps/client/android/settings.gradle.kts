pluginManagement {
    val properties = java.util.Properties()
    // Written by Flutter before each build.
    file("local.properties").inputStream().use { properties.load(it) }
    includeBuild("${properties.getProperty("flutter.sdk")}/packages/flutter_tools/gradle")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

// What these bring along is in gradle/verification-metadata.xml with its checksums, and nothing else gets in.
plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
