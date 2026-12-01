pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "Bylta"
// Pure Kotlin port of ByltaKit/ByltaEngine (+ weather clients), checked against the Swift engine's golden vectors.
include(":engine")
// The Android app: Compose UI, Glance widget, WorkManager refresh.
include(":app")
