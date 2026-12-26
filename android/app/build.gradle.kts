import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// release 签名：android/key.properties 存在就用它，不存在退回 debug 签名
// （这样只 clone 代码、没拿密钥库的人仍然能 flutter run --release）。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// Only package-matched, public client settings enter the APK. Neither SDK
// needs a configuration file for the polling-only build.
fun clientConfig(path: String) = file(path).takeIf { it.isFile }
    ?.let { JsonSlurper().parse(it) as Map<*, *> }

val packageId = (findProperty("appId") as String?) ?: "kano.xiaolubao.com"
val firebase = clientConfig("google-services.json")
val firebaseClient = (firebase?.get("client") as? List<*>)?.filterIsInstance<Map<*, *>>()?.find {
    val info = it["client_info"] as? Map<*, *>
    (info?.get("android_client_info") as? Map<*, *>)?.get("package_name") == packageId
}
val firebaseProject = (firebase?.get("project_info") as? Map<*, *>)?.takeIf { firebaseClient != null }
val agc = clientConfig("agconnect-services.json")
val huawei = (agc?.get("client") as? Map<*, *>)?.takeIf { client ->
    // Single-app AGC 3.0 exports can omit the package. Never apply these to a side build.
    val declared = client["package_name"] ?: (agc["app_info"] as? Map<*, *>)?.get("package_name")
    if (declared != null) declared == packageId else {
        val app = (agc["appInfos"] as? List<*>)?.singleOrNull() as? Map<*, *>
        val info = app?.get("client") as? Map<*, *>
        packageId == "kano.xiaolubao.com" && agc["configuration_version"] == "3.0" &&
            info != null && client["app_id"] != null && info["app_id"] == client["app_id"] &&
            (info["package_name"] ?: packageId) == packageId
    }
}

android {
    namespace = "kano.xiaolubao.com"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 允许外部覆盖包名，用来出「可与正式包共存」的旁路包（例如包名末尾加 1）。
        // 不传 -PappId / ORG_GRADLE_PROJECT_appId 时行为与原来完全一致。
        applicationId = packageId
        val clientInfo = firebaseClient?.get("client_info") as? Map<*, *>
        val apiKey = (firebaseClient?.get("api_key") as? List<*>)?.firstOrNull() as? Map<*, *>
        mapOf(
            "FCM_APP_ID" to clientInfo?.get("mobilesdk_app_id"),
            "FCM_API_KEY" to apiKey?.get("current_key"),
            "FCM_PROJECT" to firebaseProject?.get("project_id"),
            "FCM_SENDER" to firebaseProject?.get("project_number"),
            "HMS_APP_ID" to huawei?.get("app_id"),
            "HMS_CP_ID" to huawei?.get("cp_id"),
            "HMS_PROJECT" to huawei?.get("project_id"),
        ).forEach { (key, value) ->
            buildConfigField("String", key, JsonOutput.toJson(value?.toString().orEmpty()))
        }
        manifestPlaceholders["hmsAppId"] = "appid=" + (huawei?.get("app_id") ?: "")
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures { buildConfig = true }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                // 密钥库放在 android/ 下，不是 android/app/：必须相对 rootProject 解析，
                // 否则 file() 会去 app/ 里找，报 "Keystore file not found"。
                storeFile = keystoreProperties.getProperty("storeFile")?.let { rootProject.file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // 这一版是自用分发包，不裁 R8：Flutter 侧已 tree-shake 图标字体，
            // 再叠一层代码混淆只会让崩溃栈难读。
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
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.firebase:firebase-messaging:26.0.3")
    implementation("com.huawei.hms:push:6.13.0.302")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    testImplementation("org.xerial:sqlite-jdbc:3.49.1.0")
}

flutter {
    source = "../.."
}
