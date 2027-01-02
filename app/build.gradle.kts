import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}
// Firebase (phone sign-in, live rides) switches on when app/google-services.json exists; without it the app runs its on-device demo.
// Crashlytics rides along: it uploads the R8 mapping file with release builds so crash stacks are readable.
if (file("google-services.json").exists()) { apply(plugin = "com.google.gms.google-services"); apply(plugin = "com.google.firebase.crashlytics") }

android {
    namespace = "com.bucks.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.bucks.app"
        minSdk = 26
        targetSdk = 36
        // CI passes the GitHub run number, so every test build is newer than the last and installs over it; a local build is 1.
        val buildNumber = System.getenv("BUILD_NUMBER")?.toIntOrNull() ?: 1
        // Play releases (android-release.yml) set VERSION_CODE and VERSION_NAME from the release tag; test builds use the run number.
        versionCode = System.getenv("VERSION_CODE")?.toIntOrNull() ?: buildNumber
        versionName = System.getenv("VERSION_NAME")?.takeIf { it.isNotBlank() } ?: "0.2.$buildNumber"
        buildConfigField("int", "BUILD_NUMBER", "$buildNumber")
        // Where test builds are published (GitHub Releases "build-N"), and which branch this one came from: the in-app
        // updater only offers newer builds of the same branch.
        buildConfigField("String", "UPDATE_REPO", "\"infin8sync69-source/bucks-Mobile\"")
        buildConfigField("String", "BUILD_BRANCH", "\"${System.getenv("BUILD_BRANCH") ?: ""}\"")
        val props = Properties().apply { val f = rootProject.file("local.properties"); if (f.exists()) f.inputStream().use { load(it) } }
        // Supabase project (see SUPABASE_SETUP.md): from local.properties, or environment variables on CI.
        fun cfg(k: String) = props.getProperty(k) ?: System.getenv(k) ?: ""
        buildConfigField("String", "SUPABASE_URL", "\"${cfg("SUPABASE_URL")}\"")
        buildConfigField("String", "SUPABASE_ANON_KEY", "\"${cfg("SUPABASE_ANON_KEY")}\"")
        // Help, grievance and legal pages (IT Rules 2021, DPDP Act, Play policy). Override per environment; the defaults are the public
        // pages published from docs/legal by GitHub Pages.
        buildConfigField("String", "SUPPORT_EMAIL", "\"${cfg("SUPPORT_EMAIL")}\"")
        buildConfigField("String", "GRIEVANCE_OFFICER", "\"${cfg("GRIEVANCE_OFFICER")}\"")
        buildConfigField("String", "LEGAL_BASE_URL", "\"${cfg("LEGAL_BASE_URL").ifBlank { "https://infin8sync69-source.github.io/bucks-Mobile/legal" }}\"")
        // Mapbox public token (pk.*, made to ship inside apps): map tiles, place search and routes. Override with MAPBOX_TOKEN in local.properties or CI; empty falls back to OpenStreetMap servers.
        // The assistant's on-device intent model (ai/IntentModel.kt): where it is downloaded from and its SHA-256 (ml/intent/README.md,
        // run 4). Never bundled. It is only fetched once the server's settings row intent_tier1_enabled is 1.
        buildConfigField("String", "INTENT_MODEL_URL", "\"${cfg("INTENT_MODEL_URL").ifBlank { "https://lboxctryrktwdsvywfqp.supabase.co/storage/v1/object/public/models/bucks-intent-run4_q8_ekv1024.litertlm" }}\"")
        buildConfigField("String", "INTENT_MODEL_SHA256", "\"${cfg("INTENT_MODEL_SHA256").ifBlank { "430cf43106da07c0da1855f22eba555bb6903fc37605512c2294d2ce7f53d236" }}\"")
        buildConfigField("String", "MAPBOX_TOKEN", "\"${props.getProperty("MAPBOX_TOKEN") ?: System.getenv("MAPBOX_TOKEN") ?: ""}\"")
    }
    // The pilot key (a CI secret, see scripts/setup-pilot-signing.sh). Every test build must carry the same signature, or Android
    // refuses to install it over the previous one. Without the secret, builds fall back to a throwaway debug key.
    val pilotKeystore = System.getenv("PILOT_KEYSTORE_FILE")?.let { file(it) }?.takeIf { it.exists() }
    // The Play upload key (CI secrets, see scripts/setup-upload-signing.sh), only for release bundles sent to Google Play. Google re-signs
    // them with the app signing key it holds (Play App Signing). Without it, release builds come out unsigned (CI still checks they build).
    val uploadKeystore = System.getenv("UPLOAD_KEYSTORE_FILE")?.let { file(it) }?.takeIf { it.exists() }
    // -Psmoke: a release build (same R8 rules) with the demo sign-in (code 1234) on, so CI can walk the minified app on an emulator.
    // Never a Play build: it refuses to build with the upload key present.
    val smoke = (findProperty("smoke") as String?) == "true"
    if (smoke && uploadKeystore != null) throw GradleException("-Psmoke builds must not be signed with the upload key")
    signingConfigs {
        if (pilotKeystore != null) create("pilot") {
            storeFile = pilotKeystore; storePassword = System.getenv("PILOT_KEYSTORE_PASSWORD"); keyAlias = "pilot"; keyPassword = System.getenv("PILOT_KEYSTORE_PASSWORD")
        }
        if (uploadKeystore != null) create("upload") {
            storeFile = uploadKeystore; storePassword = System.getenv("UPLOAD_KEYSTORE_PASSWORD"); keyAlias = "upload"; keyPassword = System.getenv("UPLOAD_KEYSTORE_PASSWORD")
        }
    }
    buildTypes {
        debug {
            if (pilotKeystore != null) signingConfig = signingConfigs.getByName("pilot")
            // Test builds update themselves from GitHub Releases (data/AppUpdate.kt). Never in a Play build: Play forbids self-updating.
            buildConfigField("boolean", "SELF_UPDATE", "true")
            buildConfigField("boolean", "DEMO", "true")
        }
        release {
            if (uploadKeystore != null) signingConfig = signingConfigs.getByName("upload")
            buildConfigField("boolean", "SELF_UPDATE", "false")
            buildConfigField("boolean", "DEMO", smoke.toString())
            // R8 shrinks and optimises the release build; Compose is several times faster than in a debug build.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true; buildConfig = true }
    // Encrypted chats (docs/E2EE_ARCHITECTURE.md): the committed UniFFI bindings of crypto/, and the native library
    // scripts/crypto/build-android.sh writes (CI runs it before Gradle; never committed). Without the .so files the app still builds and
    // encrypted chats report "unavailable" (data/e2ee/E2eeNative.kt).
    sourceSets["main"].java.srcDir("src/main/uniffi")
    sourceSets["main"].jniLibs.srcDir(rootProject.file("crypto/target/android-jniLibs"))
    // Android 13+ lists the app's languages in system settings (generated from the res/values-* folders; see res/resources.properties).
    androidResources { generateLocaleConfig = true }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.appcompat)
    implementation(libs.libphonenumber)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.core.splashscreen)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.ui)
    implementation(libs.androidx.ui.graphics)
    implementation(libs.androidx.ui.tooling.preview)
    implementation(libs.androidx.material3)
    implementation(libs.androidx.material.icons)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.androidx.material3.window)
    implementation(libs.coil.compose)
    implementation(libs.play.app.update)
    implementation(libs.androidx.biometric)
    implementation(libs.androidx.fragment.ktx)
    implementation(libs.play.services.location)
    implementation(libs.play.installreferrer)
    implementation(libs.play.services.code.scanner)
    implementation(libs.osmdroid)
    implementation(libs.haze)
    implementation(libs.zxing.core)
    implementation(libs.androidx.media3.exoplayer)
    implementation(libs.androidx.media3.ui)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.auth)
    implementation(libs.firebase.messaging)
    implementation(libs.firebase.analytics)
    implementation(libs.firebase.crashlytics)
    implementation(libs.firebase.appcheck.playintegrity)
    implementation(platform(libs.supabase.bom))
    implementation(libs.supabase.postgrest)
    implementation(libs.supabase.realtime)
    implementation(libs.supabase.storage)
    implementation(libs.ktor.client.okhttp)
    implementation(libs.kotlinx.coroutines.play.services)
    implementation(libs.litertlm.android)
    implementation(libs.livekit.android)
    implementation(libs.razorpay.checkout)
    implementation(libs.mlkit.translate)
    implementation(libs.mlkit.language.id)
    implementation("${libs.jna.get()}@aar")
    debugImplementation(libs.androidx.ui.tooling)
    testImplementation(libs.junit)
}
