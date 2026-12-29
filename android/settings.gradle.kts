pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")

// Build a local copy so customization never changes the shared pub cache.
findProject(":just_audio")?.let { audio ->
    val source = audio.projectDir
    val local = file(".gradle/kmusic-just-audio")
    listOf("build.gradle.kts", "src/main").forEach {
        source.resolve(it).copyRecursively(local.resolve(it), overwrite = true)
    }
    val pkg = local.resolve("src/main/java/com/ryanheise/just_audio")
    file("KMusicRenderer.java").copyTo(pkg.resolve("KMusicRenderer.java"), overwrite = true)
    fun patch(name: String, vararg changes: Pair<String, String>) {
        val target = pkg.resolve(name)
        var code = target.readText()
        for ((from, to) in changes) {
            check(code.contains(from)) { "Review KMusic renderer integration for updated just_audio" }
            code = code.replace(from, to)
        }
        target.writeText(code)
    }
    patch("JustAudioPlugin.java", "BinaryMessenger messenger = binding.getBinaryMessenger();" to
        "BinaryMessenger messenger = binding.getBinaryMessenger(); KMusicRenderer.register(messenger);")
    patch("AudioPlayer.java",
        "private ExoPlayer player;" to "private ExoPlayer player; private KMusicRenderer output;",
        "RenderersFactory renderersFactory =" to "output = new KMusicRenderer(context); RenderersFactory renderersFactory =",
        "new DefaultRenderersFactory(context)" to "output",
        "player = builder.build();" to "player = builder.build(); output.attach(player);",
        "player.release();" to "output.detach(); player.release();")
    audio.projectDir = local
}
