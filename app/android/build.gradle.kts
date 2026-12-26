import com.android.Version
import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.variant.ApplicationAndroidComponentsExtension
import com.android.build.api.variant.LibraryAndroidComponentsExtension
import org.jetbrains.kotlin.gradle.plugin.getKotlinPluginVersion

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

// Some Flutter packages still declare their own, older AGP and Kotlin
// buildscript classpaths. Resolve only those two tools to the plugins already
// loaded from settings.gradle.kts. Keep the app's runtime dependencies intact.
val androidPluginVersion = Version.ANDROID_GRADLE_PLUGIN_VERSION
val kotlinPluginVersion = project.getKotlinPluginVersion()

// Flutter's APK filter does not limit CMake builds in library modules.
// Only build JNI for the 64-bit targets also supported by EasyLink-Core.
val nativeAbis = providers.gradleProperty("target-platform")
    .orElse("android-arm64,android-x64")
    .get().split(',').mapNotNull { target ->
        when (target.trim()) {
            "android-arm64" -> "arm64-v8a"
            "android-x64" -> "x86_64"
            else -> null
        }
    }.toSet()

project(":app") {
    pluginManager.withPlugin("com.android.application") {
        extensions.getByType<ApplicationAndroidComponentsExtension>().finalizeDsl { app ->
            // Direct Gradle calls can also use Flutter's NDK provisioning CMake project.
            app.externalNativeBuild.cmake.version = "4.4.5"
            if (!app.splits.abi.isEnable && nativeAbis.isNotEmpty()) {
                app.defaultConfig.ndk.abiFilters.apply {
                    clear()
                    addAll(nativeAbis)
                }
            }
        }
    }
}

subprojects {
    buildscript.configurations.configureEach {
        if (name == "classpath") {
            resolutionStrategy.eachDependency {
                when ("${requested.group}:${requested.name}") {
                    "com.android.tools.build:gradle" -> useVersion(androidPluginVersion)
                    "org.jetbrains.kotlin:kotlin-gradle-plugin" -> useVersion(kotlinPluginVersion)
                }
            }
        }
    }
    project.evaluationDependsOn(":app")

    // Flutter plugins may request a second NDK or SDK from the Flutter
    // template. Share the app's build tools, without changing plugin sources,
    // minimum Android versions or the app's runtime target.
    pluginManager.withPlugin("com.android.library") {
        val app = project(":app").extensions.getByType<ApplicationExtension>()
        extensions.getByType<LibraryAndroidComponentsExtension>().finalizeDsl { library ->
            library.compileSdk = app.compileSdk
            library.compileSdkMinor = app.compileSdkMinor
            library.buildToolsVersion = app.buildToolsVersion
            library.ndkVersion = app.ndkVersion
            if (library.externalNativeBuild.cmake.path != null) {
                library.externalNativeBuild.cmake.version = app.externalNativeBuild.cmake.version
                if (library.defaultConfig.ndk.abiFilters.isEmpty()) {
                    library.defaultConfig.ndk.abiFilters.addAll(nativeAbis)
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
