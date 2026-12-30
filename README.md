# KMusic

KMusic is an Android player for the music files you keep on your phone. Scan folders or import tracks, then browse your collection by song, album, artist, or playlist. Quick Play and Recently Added give you a place to start listening.

- Play FLAC, WAV, MP3, and more. Turn on audio specs to see the file format, sample rate, and bitrate when available.
- Find synced lyrics and animated album artwork when available. You can also import or paste lyrics and choose your own artwork.
- Use Rewind to see your listening time and top songs, artists, albums, and genres by month, year, or all time.
- Immersive Now Playing blends tall animated artwork into the player when available, and frames static covers cleanly over a color gradient otherwise.
- Choose which folders to scan, arrange your library in a custom order, and swipe a song to add it to the queue.
- Edit track and album details, set a release type, or let KMusic detect it. Find more releases by the same artist on the album page.

## Screenshots

<p align="center">
  <img src="docs/screenshots/home.jpg" alt="Home with Quick Play and Recently Added" width="29%">
  <img src="docs/screenshots/audio-formats.jpg" alt="Now Playing with FLAC audio specs" width="29%">
  <img src="docs/screenshots/artwork-and-lyrics.jpg" alt="Animated artwork and synced lyrics" width="29%">
</p>

<p align="center">
  <img src="docs/screenshots/rewind.jpg" alt="Rewind listening stats and story" width="29%">
  <img src="docs/screenshots/customize.jpg" alt="Track editing and album artwork options" width="29%">
</p>


## Install on Android

[Download the latest KMusic APK](https://github.com/Kazu450/KMusic/releases/latest). If Android shows **App scan recommended**, tap **Scan app** and wait for the result.

## Build from source

Install Flutter with Dart 3.13.2 or later and set up the Android SDK. From the repository root, run the following with an Android device or emulator connected.

```sh
flutter pub get
flutter run
```

Run the test suite with `flutter test`.

## License

KMusic is available under the [MIT License](LICENSE).
