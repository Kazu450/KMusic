# KMusic

KMusic is an Android player for the music files you keep on your phone. Scan folders or import tracks, then browse your collection by song, album, artist, or playlist. Quick Play and Recently Added give you a place to start listening.

- Play FLAC, WAV, MP3, and more. Turn on audio specs to see the file format, sample rate, and bitrate when available.
- Find synced lyrics and animated album artwork when available. You can also import or paste lyrics and choose your own artwork.
- Use Rewind to see your listening time and top songs, artists, albums, and genres by month, year, or all time.
- Edit track and album details and customize how Now Playing looks.

## Screenshots

<p align="center">
  <img src="docs/screenshots/home.png" alt="Home with Quick Play and Recently Added" width="29%">
  <img src="docs/screenshots/audio-formats.png" alt="Now Playing with FLAC audio specs" width="29%">
  <img src="docs/screenshots/artwork-and-lyrics.png" alt="Animated artwork and synced lyrics" width="29%">
</p>

<p align="center">
  <img src="docs/screenshots/rewind.png" alt="Rewind listening stats and story" width="29%">
  <img src="docs/screenshots/customize.png" alt="Track editing and album artwork options" width="29%">
</p>


## Install on Android

When an APK is published, download it from [GitHub Releases](https://github.com/Kazu450/KMusic/releases). If Android shows **App scan recommended**, tap **Scan app** and wait for the result.

## Build from source

Install Flutter with Dart 3.13.2 or later and set up the Android SDK. From the repository root, run the following with an Android device or emulator connected.

```sh
flutter pub get
flutter run
```

Run the test suite with `flutter test`.

## License

KMusic is available under the [MIT License](LICENSE).
