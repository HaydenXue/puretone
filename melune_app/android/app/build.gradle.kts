import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val parentKeystorePropsFile = file("../../../../melune-v280-wt/android/keystore.properties")
val ksProps = Properties()
if (parentKeystorePropsFile.exists()) {
    parentKeystorePropsFile.inputStream().use { ksProps.load(it) }
}
val ksPathRaw = ksProps.getProperty("storeFile", "")
val resolvedKsFile = if (ksPathRaw.isNotBlank()) {
    val f = file(ksPathRaw)
    if (f.exists()) f else file("../../../../melune-v280-wt/android/app/$ksPathRaw")
} else null
val hasLocalSigning = resolvedKsFile != null && resolvedKsFile.exists() && ksProps.getProperty("storePassword", "").isNotBlank()

android {
    namespace = "com.xhd2005.puretone.v3"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.xhd2005.puretone"
        minSdk = 24
        targetSdk = 35
        versionCode = 316
        versionName = "3.0.0-beta.10"

        // Strictly align packaged native ABIs with Flutter's compiled target-platform(s)
        // so transitive AARs (androidx.datastore / dartjni) NEVER leak orphan x86_64 or
        // armeabi-v7a .so folders without a matching libflutter.so (which causes SIGSEGV
        // under Android PackageManager primaryCpuAbi selection on x86_64 emulators / 32-bit devices).
        val targetPlatformsRaw = (project.findProperty("target-platform") as? String)
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            .orEmpty()
        val abiMap = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val resolvedAbis = targetPlatformsRaw.mapNotNull { abiMap[it] }.distinct()
        ndk {
            abiFilters.clear()
            if (resolvedAbis.isNotEmpty()) {
                abiFilters.addAll(resolvedAbis)
            } else {
                abiFilters.addAll(listOf("arm64-v8a", "x86_64"))
            }
        }
    }

    flavorDimensions += "edition"
    productFlavors {
        create("mobile") {
            dimension = "edition"
            applicationId = "com.xhd2005.puretone"
            buildConfigField("String", "MELUNE_EDITION", "\"mobile\"")
        }
        create("tv") {
            dimension = "edition"
            applicationId = "com.xhd2005.puretone.tv"
            buildConfigField("String", "MELUNE_EDITION", "\"tv\"")
        }
        create("car") {
            dimension = "edition"
            applicationId = "com.xhd2005.puretone.car"
            buildConfigField("String", "MELUNE_EDITION", "\"car\"")
        }
    }

    signingConfigs {
        if (hasLocalSigning) {
            create("release") {
                storeFile = resolvedKsFile
                storePassword = ksProps.getProperty("storePassword")
                keyAlias = ksProps.getProperty("keyAlias", "puretone")
                keyPassword = ksProps.getProperty("keyPassword", ksProps.getProperty("storePassword"))
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasLocalSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation(project(":upnpcast"))
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-session:1.5.1")
    implementation("androidx.media3:media3-datasource-okhttp:1.5.1")
    implementation("androidx.media3:media3-database:1.5.1")
    implementation("androidx.concurrent:concurrent-futures:1.2.0")
    implementation("com.google.guava:guava:33.3.1-android")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("com.github.HChenX:SuperLyricApi:4.0")
    implementation("com.github.xiaowine:Lyric-Getter-Api:6.0.0")
    implementation("com.google.zxing:core:3.5.3")
}

flutter {
    source = "../.."
}
