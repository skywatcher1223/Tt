import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// توقيع الإصدار: إن وُجد الملف android/key.properties نوقّع به، وإلا نرجع لتوقيع التجربة (التطبيق يبنى في الحالتين)
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.hatv.hatv_phone"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.hatv.hatv_phone"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // AnaShot Yacine provider declares minSdk 24.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
        }
    }
}

// أمان الإصدار: بناء release بدون key.properties كان يمرّ بصمت بتوقيع التجربة، وهذا يغيّر بصمة التوقيع
// (فتُعتبر كل النسخ «معدّلة» في وضع block). الآن يتوقف مع رسالة واضحة.
// للبناء التجريبي عن قصد: flutter build apk --release -Pallow-debug-signing=true
gradle.taskGraph.whenReady {
    val releaseRequested = allTasks.any {
        val n = it.name
        (n.startsWith("assemble") || n.startsWith("bundle")) && n.endsWith("Release")
    }
    val allowDebug = project.findProperty("allow-debug-signing") == "true"
    if (releaseRequested && !hasReleaseKey && !allowDebug) {
        throw GradleException(
            "android/key.properties غير موجود: لن نبني release بتوقيع التجربة. " +
                "انسخ android/key.properties.example إلى key.properties واملأه، " +
                "أو أضف -Pallow-debug-signing=true لبناء تجريبي."
        )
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
    // Dependency required by the AnaShot Yacine provider module.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
