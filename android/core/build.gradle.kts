import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// All logic of the app, as plain Kotlin for the JVM: no Android classes, so it
// is tested with ordinary unit tests.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    api(libs.kotlinx.serialization.json)
    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
}

tasks.test {
    // The captured requests and responses in docs/api-samples and the settings in
    // .env are the single source of truth for the tests.
    val repoRoot = rootProject.projectDir.parentFile
    systemProperty("baytrip.apiSamplesDir", repoRoot.resolve("docs/api-samples").absolutePath)
    systemProperty("baytrip.envFile", repoRoot.resolve(".env").absolutePath)
    inputs.dir(repoRoot.resolve("docs/api-samples")).withPropertyName("apiSamples")
    inputs.file(repoRoot.resolve(".env")).withPropertyName("envFile")
    testLogging { events("failed") }
}
