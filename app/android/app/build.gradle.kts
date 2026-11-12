plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.lyseibug.deskdock"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.lyseibug.deskdock"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

val copyDeskDockReleaseApk = tasks.register("copyDeskDockReleaseApk") {
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    val sourceApk = flutterApkDir.map { it.file("app-release.apk").asFile }
    val targetApk = flutterApkDir.map { it.file("DeskDock.apk").asFile }
    inputs.file(sourceApk).withPathSensitivity(PathSensitivity.NAME_ONLY)
    outputs.file(targetApk)
    doLast {
        val src = sourceApk.get()
        if (src.exists()) {
            src.copyTo(targetApk.get(), overwrite = true)
        }
    }
}

tasks.matching { it.name == "assembleRelease" }.configureEach {
    finalizedBy(copyDeskDockReleaseApk)
}
