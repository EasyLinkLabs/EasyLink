import com.android.build.api.variant.HostTestBuilder

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.easylinklabs.easylink"
    compileSdk = 37
    compileSdkMinor = 2
    buildToolsVersion = "37.0.0"
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.easylinklabs.easylink"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // WebRTC also ships 32-bit libraries. Keep APK ABI declarations aligned
    // with Flutter and EasyLink-Core without overriding --target-platform.
    packaging {
        jniLibs.excludes += setOf("**/armeabi-v7a/**", "**/x86/**")
    }

    buildTypes {
        release {
            // The isolated Android signer replaces this preview signature when
            // enabled. Gradle never receives a publication key or password.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

// AGP 9 enables unit tests only for debug by default. CI also exercises
// the release variant. Keep the additional test task local to this app.
androidComponents {
    beforeVariants(selector().withBuildType("release")) { variant ->
        variant.hostTests.getValue(HostTestBuilder.UNIT_TEST_TYPE).enable = true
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

dependencies {
    implementation("androidx.activity:activity:1.10.1")
    implementation("androidx.core:core:1.13.1")
    testImplementation("junit:junit:4.13.2")
}
