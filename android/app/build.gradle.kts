import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式版的簽章：key.properties（不進版控）寫 storeFile、storePassword、keyAlias、keyPassword。
// 依序找：環境變數 ARTHUR_DRIVE_KEY_PROPERTIES 指的檔案 → 家目錄的 Keys/arthur-drive/key.properties → android/key.properties。
// 金鑰放在專案資料夾外（家目錄的 Keys），在這台電腦上工作的 agent 讀不到（見 README）。
// storeFile 可以是絕對路徑、~/ 開頭，或相對於 key.properties 所在的資料夾。
// 金鑰弄丟就不能再發新版給已經安裝的人，一定要另外備份。沒有這個檔時正式版建置會失敗，不會退回除錯用的金鑰。
val keyPropertiesFile: File? = listOfNotNull(
    System.getenv("ARTHUR_DRIVE_KEY_PROPERTIES")?.takeIf { it.isNotBlank() }?.let { File(it) },
    File(System.getProperty("user.home"), "Keys/arthur-drive/key.properties"),
    rootProject.file("key.properties"),
).firstOrNull { it.isFile }
val keyProperties = Properties().apply {
    keyPropertiesFile?.inputStream()?.use { load(it) }
}

fun keyStoreFile(path: String): File {
    val expanded = if (path.startsWith("~/")) File(System.getProperty("user.home"), path.substring(2)) else File(path)
    return if (expanded.isAbsolute) expanded else File(keyPropertiesFile!!.parentFile, path)
}

android {
    namespace = "io.github.arthur_drive.arthur_drive_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        if (keyProperties.containsKey("storeFile")) {
            create("release") {
                storeFile = keyStoreFile(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    defaultConfig {
        applicationId = "io.github.arthur_drive.arthur_drive_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfigs.findByName("release")?.let { signingConfig = it }
        }
    }
}

// 只有建正式版時才檢查（除錯版照樣能建）。
tasks.matching { it.name == "assembleRelease" || it.name == "bundleRelease" }.configureEach {
    doFirst {
        if (!keyProperties.containsKey("storeFile")) {
            throw GradleException("找不到 key.properties（家目錄的 Keys/arthur-drive/ 或 android/）：正式版要用自己的簽章金鑰（見 README）")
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
