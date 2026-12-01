# Bylta for Android

The same app as the iPhone version: a native Kotlin port of the Bayesian engine (`engine/`) and a Jetpack Compose app
(`app/`) with a home-screen widget (Glance) and a background refresh (WorkManager). Standalone for now: no family
sharing with an iPhone (that uses iCloud).

**The engine is checked against the Swift one.** `ByltaKit/Sources/ByltaGolden` runs 400 random days and children and
40 family fits through the Swift engine and writes inputs and outputs to `engine/src/test/resources/golden.json`;
`GoldenTest` requires the Kotlin port to reproduce every number (to 1e-9), decision and reason text. After changing the
Swift engine:

    cd ByltaKit && swift run ByltaGolden ../android/engine/src/test/resources/golden.json
    cd ../android && ./gradlew :engine:test

Build and install (JDK 21, Android SDK):

    export JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
    ./gradlew :app:installDebug
