import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'player_options.dart';

import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/audio_track.dart';

enum SleepTimerMode { off, minutes, endOfTrack }

class KazuAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  KazuAudioHandler({
    AudioPlayer? player,
    Future<bool> Function()? focusRequester,
    Duration startupCommandTimeout = const Duration(seconds: 2),
    Duration stallRecoveryTimeout = const Duration(seconds: 6),
  }) : _focusRequester = focusRequester,
       _startupCommandTimeout = startupCommandTimeout,
       _stallRecoveryTimeout = stallRecoveryTimeout {
    if (player != null) {
      _androidEqualizer = null;
      _player = player;
    } else if (Platform.isAndroid) {
      _androidEqualizer = AndroidEqualizer();
      _player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        audioPipeline: AudioPipeline(androidAudioEffects: [_androidEqualizer!]),
      );
    } else {
      _androidEqualizer = null;
      _player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
      );
    }
    _bindPlayerStreams();
  }

  PlayerOptions? _options;
  bool _resumeAfterDisconnect = false;
  StreamSubscription<AudioDevicesChangedEvent>? _deviceSubscription;
  void configureOutput(PlayerOptions options) {
    _options = options;
    if (!options.flag('resume') || !options.flag('disconnect'))
      _resumeAfterDisconnect = false;
    _applyOutput();
  }

  void _applyOutput() {
    final o = _options;
    if (o == null || !Platform.isAndroid) return;
    unawaited(
      const MethodChannel('kmusic/output')
          .invokeMethod<void>('set', {
            'mono': o.flag('mono'),
            'fade': _sleepMode == SleepTimerMode.endOfTrack
                ? 0
                : o.number('fade'),
          })
          .catchError(
            (Object error) =>
                _report('Audio output configuration failed', error),
          ),
    );
  }

  final Future<bool> Function()? _focusRequester;
  String? _lastPlaybackError;
  String? get lastPlaybackError => _lastPlaybackError;
  void _report(String operation, [Object? error]) {
    final reason = error is PlatformException ? error.code : error?.runtimeType;
    _lastPlaybackError = reason == null ? operation : '$operation ($reason)';
    debugPrint('KMusic: $_lastPlaybackError');
  }

  final Duration _startupCommandTimeout;
  final Duration _stallRecoveryTimeout;
  late final AudioPlayer _player;
  late final AndroidEqualizer? _androidEqualizer;
  Future<AudioSession>? _sessionSetup;
  StreamSubscription<void>? _noisySubscription;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  AudioSession? _audioSession;
  bool _pausedByInterruption = false;

  List<AudioTrack> _tracks = [];
  List<AudioTrack> _unshuffledTracks = [];
  bool _shuffleEnabled = false;
  final _shuffleModeController = StreamController<bool>.broadcast();
  Timer? _sleepTimer;
  final _sleepRemainingController = StreamController<Duration?>.broadcast();
  SleepTimerMode _sleepMode = SleepTimerMode.off;
  Duration? _sleepRemaining;
  int? _lastCompletedIndex;
  bool _hasLoadedAudio = false;
  bool _loadFailed = false;
  bool _desiredPlaying = false;
  bool _eqEnabled = false;
  bool _eqDirty = false;
  bool _eqHasBeenEnabled = false;
  bool _suppressIndexEvents = false;
  int? _pendingIndex;
  int _indexGuardToken = 0;
  int _switchToken = 0;
  Future<void>? _taskRemoval;
  Future<void>? _decoderReset;
  Timer? _playStartWatch;
  Timer? _stallWatch;
  int _playStartAttempt = 0;
  int _stallRecoveries = 0;
  int? _stoppedIndex;
  Duration? _stoppedPosition;
  int _queuedUpNextCount = 0;
  int? _lastObservedIndex;
  Duration? _lastObservedPosition;
  List<double> _eqGains = [0.0, 0.0, 0.0, 0.0, 0.0];
  Future<void> Function()? onBeforeTaskRemoved;
  void Function(String trackId, Duration? duration)? onNaturalEnd;
  void Function(Duration? position)? onHistorySeek;
  int _historySeekToken = 0;

  bool get isEqualizerSupported => _androidEqualizer != null;
  bool get hasLoadedAudio =>
      _hasLoadedAudio && _player.processingState != ProcessingState.idle;
  List<AudioTrack> get currentTracks => List.unmodifiable(_tracks);
  AudioTrack? get currentTrack {
    final idx = currentIndex;
    if (idx == null || idx < 0 || idx >= _tracks.length) return null;
    return _tracks[idx];
  }

  /// Frame-accurate position, extrapolated from the last platform update.
  Duration get livePosition {
    if (_stoppedPosition != null) return _stoppedPosition!;
    final pos = _player.position;
    if (pos > Duration.zero || hasLoadedAudio) return pos;
    return _lastObservedPosition ?? Duration.zero;
  }
  Duration? get liveDuration => _player.duration;

  Stream<Duration> get positionStream => _player.positionStream.where(
    (_) => !_loadFailed && hasLoadedAudio && _player.currentIndex != null,
  );
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<int?> get currentIndexStream => _player.currentIndexStream.where(
    (index) => !_loadFailed && (index != null || _tracks.isEmpty),
  );
  int? get currentIndex {
    final idx =
        _pendingIndex ??
        _stoppedIndex ??
        _player.currentIndex ??
        _lastObservedIndex;
    if (idx == null || idx < 0 || idx >= _tracks.length) return null;
    return idx;
  }
  bool get isPlaybackRunning =>
      hasLoadedAudio &&
      _player.playing &&
      _player.processingState != ProcessingState.completed;
  bool get isMutatingQueue => _suppressIndexEvents;
  Stream<bool> get playingStream => _player.playingStream;
  Stream<bool> get shuffleModeEnabledStream => _shuffleModeController.stream;
  bool get shuffleEnabled => _shuffleEnabled;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;
  Stream<Duration?> get sleepRemainingStream =>
      _sleepRemainingController.stream;
  SleepTimerMode get sleepMode => _sleepMode;
  Duration? get sleepRemaining => _sleepRemaining;

  void _bindPlayerStreams() {
    _player.playbackEventStream.listen((event) {
      if (!_loadFailed) {
        if (_player.playing && _player.processingState == ProcessingState.ready) {
          _playStartWatch?.cancel();
          _playStartWatch = null;
          _stallWatch?.cancel();
          _stallWatch = null;
          _stallRecoveries = 0;
        }
        playbackState.add(_transformEvent(event));
      }
    });

    _player.positionStream.listen((pos) {
      if (!_loadFailed &&
          !_suppressIndexEvents &&
          hasLoadedAudio &&
          _player.currentIndex != null) {
        _lastObservedPosition = pos;
      }
    });

    _player.loopModeStream.listen((loopMode) {
      final repeat = switch (loopMode) {
        LoopMode.off => AudioServiceRepeatMode.none,
        LoopMode.one => AudioServiceRepeatMode.one,
        LoopMode.all => AudioServiceRepeatMode.all,
      };
      playbackState.add(playbackState.value.copyWith(repeatMode: repeat));
    });

    _player.currentIndexStream.listen((index) {
      if (_suppressIndexEvents) return;
      if (index == null) {
        // Ignore transient or background-reset null indices while a queue is
        // still loaded so resumption stays on the last active track.
        if (_tracks.isEmpty) {
          _lastObservedIndex = null;
          _lastObservedPosition = null;
        }
        return;
      }
      if (_lastObservedIndex != null && index > _lastObservedIndex!) {
        final delta = index - _lastObservedIndex!;
        _queuedUpNextCount = (_queuedUpNextCount - delta).clamp(
          0,
          _tracks.length,
        );
      }
      if (index >= 0 && index < _tracks.length) {
        _lastObservedIndex = index;
      }
      if (index >= 0 && index < queue.value.length) {
        mediaItem.add(queue.value[index]);
      }
      if (_sleepMode == SleepTimerMode.endOfTrack &&
          _lastCompletedIndex != null &&
          index != _lastCompletedIndex) {
        _lastCompletedIndex = null;
        _clearSleepTimerInternal();
        pause();
      }
    });

    _player.positionDiscontinuityStream.listen((change) {
      if (_suppressIndexEvents ||
          _loadFailed ||
          change.reason != PositionDiscontinuityReason.autoAdvance)
        return;
      final previous = change.previousEvent;
      final index = previous.currentIndex;
      if (index != null && index >= 0 && index < _tracks.length) {
        onNaturalEnd?.call(_tracks[index].id, previous.duration);
      }
    });
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.ready) {
        _stallWatch?.cancel();
        _stallWatch = null;
        if (_player.playing) {
          _playStartWatch?.cancel();
          _playStartWatch = null;
          _stallRecoveries = 0;
        }
      } else if (state == ProcessingState.idle) {
        _stallWatch?.cancel();
        _stallWatch = null;
      } else if (state == ProcessingState.loading ||
          state == ProcessingState.buffering) {
        _armStallWatchIfNeeded();
      } else if (state == ProcessingState.completed) {
        _playStartWatch?.cancel();
        _playStartWatch = null;
        _stallWatch?.cancel();
        _stallWatch = null;
        final track = currentTrack;
        if (track != null && !_suppressIndexEvents && !_loadFailed) {
          onNaturalEnd?.call(track.id, _player.duration);
        }
        if (_sleepMode == SleepTimerMode.endOfTrack) {
          _lastCompletedIndex = null;
          _clearSleepTimerInternal();
        }
        // just_audio keeps `playing == true` at ProcessingState.completed when
        // the queue ends; pause and reset to 0:00 so UI & notification show
        // paused and tapping Play replays cleanly.
        unawaited(_handleQueueCompleted());
      }
    });

    _player.durationStream.listen((dur) {
      final idx = _player.currentIndex;
      if (dur == null || idx == null || idx < 0 || idx >= queue.value.length) {
        return;
      }
      final current = queue.value[idx];
      if (current.duration == null || current.duration == Duration.zero) {
        final updated = current.copyWith(duration: dur);
        final nextQueue = List<MediaItem>.from(queue.value)..[idx] = updated;
        queue.add(nextQueue);
        mediaItem.add(updated);
      }
    });
  }

  MediaItem _toMediaItem(AudioTrack track) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.displayArtists,
      album: track.album,
      duration: track.durationMs > 0
          ? Duration(milliseconds: track.durationMs)
          : null,
      artUri: track.artworkPath != null ? Uri.file(track.artworkPath!) : null,
      extras: {'filePath': track.filePath, 'format': track.format},
    );
  }

  AudioSource _toAudioSource(AudioTrack track) {
    return AudioSource.file(track.filePath, tag: _toMediaItem(track));
  }

  bool _isSameTrackOrder(List<AudioTrack> incoming) {
    if (incoming.length != _tracks.length) return false;
    for (var i = 0; i < incoming.length; i++) {
      if (incoming[i].id != _tracks[i].id ||
          incoming[i].filePath != _tracks[i].filePath) {
        return false;
      }
    }
    return true;
  }

  AndroidAudioManager? _focusManager;

  Future<AudioSession> _configureAudioSession() async {
    final session = await AudioSession.instance;
    // Keep androidWillPauseWhenDucked false on the shared session config so
    // audio_session never translates notification duck events into pauses;
    // on Android we request focus directly via AndroidAudioManager below with
    // willPauseWhenDucked: true so AudioFlinger never lowers our volume either.
    await session.configure(
      const AudioSessionConfiguration.music().copyWith(
        androidWillPauseWhenDucked: false,
      ),
    );
    _audioSession = session;
    _noisySubscription ??= session.becomingNoisyEventStream.listen((_) {
      handleBecomingNoisy();
    });
    _deviceSubscription ??= session.devicesChangedEventStream.listen(
      handleDevicesChanged,
    );
    if (!Platform.isAndroid) {
      _interruptionSubscription ??= session.interruptionEventStream.listen(
        _handleAudioInterruption,
      );
    }
    return session;
  }

  /// Pauses playback on headset/Bluetooth disconnect when configured.
  void handleBecomingNoisy() {
    if ((_options?.flag('disconnect') ?? true) &&
        (_desiredPlaying || _player.playing)) {
      unawaited(pause().catchError((_) {}));
      _resumeAfterDisconnect = _options?.flag('resume') ?? false;
    }
  }

  /// Resumes playback when a headphone/Bluetooth output reconnects after a disconnect pause.
  void handleDevicesChanged(AudioDevicesChangedEvent event) {
    if (!_resumeAfterDisconnect || _pausedByInterruption || _desiredPlaying) {
      return;
    }
    if (event.devicesAdded.any(
      (d) =>
          d.isOutput &&
          {
            // audio_session exposes the Android output categories as experimental.
            // ignore: experimental_member_use
            AudioDeviceType.wiredHeadset,
            // ignore: experimental_member_use
            AudioDeviceType.wiredHeadphones,
            // ignore: experimental_member_use
            AudioDeviceType.bluetoothA2dp,
            // ignore: experimental_member_use
            AudioDeviceType.bluetoothLe,
            // ignore: experimental_member_use
            AudioDeviceType.usbAudio,
          }.contains(d.type),
    )) {
      _resumeAfterDisconnect = false;
      unawaited(
        play().catchError(
          (Object error) =>
              _report('Auto-resume on device connect failed', error),
        ),
      );
    }
  }

  /// Handle notification focus separately from calls and permanent loss.
  void handleAndroidAudioFocus(AndroidAudioFocus focus) {
    switch (focus) {
      case AndroidAudioFocus.lossTransientCanDuck:
        // Keep playback and ongoing fades unchanged.
        break;
      case AndroidAudioFocus.lossTransient:
        if (_player.playing || _desiredPlaying) {
          unawaited(pause().catchError((_) {}));
          _pausedByInterruption = true;
        }
        break;
      case AndroidAudioFocus.loss:
        _pausedByInterruption = false;
        if (_player.playing || _desiredPlaying) {
          unawaited(pause().catchError((_) {}));
        }
        break;
      case AndroidAudioFocus.gain:
        if (_player.volume < 1.0 && !_suppressIndexEvents) {
          unawaited(_player.setVolume(1.0).catchError((_) {}));
        }
        if (_pausedByInterruption) {
          _pausedByInterruption = false;
          unawaited(play().catchError((_) {}));
        }
        break;
    }
  }

  void _handleAudioInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          // Never lower KMusic's volume when another app ducks.
          if (_player.volume < 1.0 && !_suppressIndexEvents) {
            unawaited(_player.setVolume(1.0).catchError((_) {}));
          }
          break;
        case AudioInterruptionType.pause:
          if (_player.playing || _desiredPlaying) {
            unawaited(pause().catchError((_) {}));
            _pausedByInterruption = true;
          }
          break;
        case AudioInterruptionType.unknown:
          _pausedByInterruption = false;
          if (_player.playing || _desiredPlaying) {
            unawaited(pause().catchError((_) {}));
          }
          break;
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_player.volume < 1.0 && !_suppressIndexEvents) {
            unawaited(_player.setVolume(1.0).catchError((_) {}));
          }
          break;
        case AudioInterruptionType.pause:
          if (_pausedByInterruption) {
            _pausedByInterruption = false;
            unawaited(play().catchError((_) {}));
          }
          break;
        case AudioInterruptionType.unknown:
          _pausedByInterruption = false;
          break;
      }
    }
  }

  /// Re-asserts full 1.0 player volume and re-acquires audio focus when the
  /// user returns to KMusic so sound is never left lowered by another app.
  Future<void> restoreFullVolumeAndFocus() async {
    if (_suppressIndexEvents) return;
    try {
      if (_player.volume < 1.0) {
        await _setStartupVolume(1.0);
      }
      if (_player.playing || _desiredPlaying) {
        await _tryActivateAudioSession();
      }
    } catch (_) {}
  }

  Future<bool> _tryActivateAudioSession() async {
    try {
      final existing = _audioSession;
      final session =
          existing ??
          await (_sessionSetup ??= _configureAudioSession()).timeout(
            const Duration(seconds: 2),
          );
      if (_focusRequester != null || Platform.isAndroid) {
        try {
          if (_focusRequester != null)
            return await _focusRequester().timeout(_startupCommandTimeout);
          return await (_focusManager ??= AndroidAudioManager())
              .requestAudioFocus(
                AndroidAudioFocusRequest(
                  gainType: AndroidAudioFocusGainType.gain,
                  audioAttributes: const AndroidAudioAttributes(
                    contentType: AndroidAudioContentType.music,
                    usage: AndroidAudioUsage.media,
                  ),
                  // Receive the duck event so the selected policy can handle it.
                  willPauseWhenDucked: true,
                  onAudioFocusChanged: handleAndroidAudioFocus,
                ),
              )
              .timeout(const Duration(seconds: 2));
        } catch (error) {
          _report(
            'Audio focus request failed, trying session activation',
            error,
          );
          _focusManager = null;
        }
      }
      return await session.setActive(true).timeout(const Duration(seconds: 2));
    } catch (error) {
      _report('Audio session activation failed', error);
      return false;
    } finally {
      _sessionSetup = null;
    }
  }

  Future<void> _setStartupVolume(double volume) =>
      _player.setVolume(volume).timeout(_startupCommandTimeout);

  void _markLoadFailed(int index, Duration position) {
    _playStartWatch?.cancel();
    _playStartWatch = null;
    _stallWatch?.cancel();
    _stallWatch = null;
    _playStartAttempt++;
    _hasLoadedAudio = false;
    _desiredPlaying = false;
    _loadFailed = true;
    _stoppedIndex = index;
    _stoppedPosition = position;
    _lastObservedIndex = index;
    _lastObservedPosition = position;
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
        updatePosition: position,
        queueIndex: index,
      ),
    );
  }

  void _armStallWatchIfNeeded() {
    if (!_desiredPlaying ||
        _suppressIndexEvents ||
        !_hasLoadedAudio ||
        _loadFailed ||
        _playStartWatch != null ||
        _stallWatch != null ||
        _taskRemoval != null) {
      return;
    }
    final token = _switchToken;
    final attempt = _playStartAttempt;
    _stallWatch = Timer(_stallRecoveryTimeout, () {
      _stallWatch = null;
      if (!_desiredPlaying ||
          _suppressIndexEvents ||
          _loadFailed ||
          _taskRemoval != null ||
          token != _switchToken ||
          attempt != _playStartAttempt) {
        return;
      }
      final state = _player.processingState;
      if (state != ProcessingState.loading &&
          state != ProcessingState.buffering) {
        return;
      }
      final index = currentIndex ?? 0;
      final position = livePosition;
      if (_stallRecoveries >= 1 || _tracks.isEmpty) {
        _report('Playback stalled in $state');
        _markLoadFailed(index, position);
        return;
      }
      _stallRecoveries++;
      _report('Recovering stalled playback in $state');
      final tracks = List<AudioTrack>.of(_tracks);
      final original = List<AudioTrack>.of(_unshuffledTracks);
      final recoveryToken = ++_switchToken;
      final recoveryAttempt = ++_playStartAttempt;
      _hasLoadedAudio = false;
      unawaited(() async {
        try {
          await _resetDecoder();
          if (!_desiredPlaying ||
              recoveryToken != _switchToken ||
              recoveryAttempt != _playStartAttempt ||
              _taskRemoval != null) {
            return;
          }
          await _playTrackList(
            tracks,
            initialIndex: index,
            initialPosition: position,
            unshuffledSource: original,
            allowStartRecovery: false,
          );
        } catch (error) {
          _report('Stall recovery failed', error);
          if (recoveryToken == _switchToken &&
              recoveryAttempt == _playStartAttempt) {
            _markLoadFailed(index, position);
          }
        }
      }());
    });
  }

  Future<void> _resetDecoder() async {
    final pending = _decoderReset;
    if (pending != null) return pending;
    final reset = _player.stop().timeout(const Duration(seconds: 3));
    _decoderReset = reset;
    try {
      await reset;
    } finally {
      if (identical(_decoderReset, reset)) _decoderReset = null;
    }
  }

  Future<void> _launchPlayer(int token, {bool allowRecovery = true}) async {
    if (!_desiredPlaying ||
        token != _switchToken ||
        (_player.playing && _player.processingState == ProcessingState.ready)) {
      return;
    }
    final attempt = ++_playStartAttempt;
    bool stillRequested() =>
        _desiredPlaying &&
        token == _switchToken &&
        attempt == _playStartAttempt;

    final active = await _tryActivateAudioSession();
    if (!stillRequested()) return;
    if (!active) {
      // Keep the prepared queue for a later explicit Play without decoder recovery.
      _desiredPlaying = false;
      _playStartWatch?.cancel();
      _playStartWatch = null;
      _stallWatch?.cancel();
      _stallWatch = null;
      _report('Audio focus unavailable');
      playbackState.add(
        playbackState.value.copyWith(
          playing: false,
          processingState: AudioProcessingState.ready,
          updatePosition: livePosition,
          queueIndex: _pendingIndex ?? currentIndex,
        ),
      );
      return;
    }

    final index = _pendingIndex ?? currentIndex ?? 0;
    final position = livePosition;
    final tracks = List<AudioTrack>.of(_tracks);
    final original = List<AudioTrack>.of(_unshuffledTracks);
    Future<void> recoverStart() async {
      if (!stillRequested() || _taskRemoval != null) return;
      _playStartWatch?.cancel();
      _playStartWatch = null;
      _stallWatch?.cancel();
      _stallWatch = null;
      _playStartAttempt++;
      final recoveryAttempt = _playStartAttempt;
      final recoveryToken = ++_switchToken;
      _hasLoadedAudio = false;
      try {
        await _resetDecoder();
        if (!_desiredPlaying ||
            recoveryToken != _switchToken ||
            recoveryAttempt != _playStartAttempt ||
            _taskRemoval != null) {
          return;
        }
        if (allowRecovery) {
          await _playTrackList(
            tracks,
            initialIndex: index,
            initialPosition: position,
            unshuffledSource: original,
            allowStartRecovery: false,
          );
        } else {
          _markLoadFailed(index, position);
        }
      } catch (error) {
        _report('Playback recovery failed', error);
        if (recoveryToken == _switchToken &&
            recoveryAttempt == _playStartAttempt) {
          _markLoadFailed(index, position);
        }
      }
    }

    // just_audio's play future normally lives until pause or the end of the
    // track. Watch startup state separately and repair one failed start.
    _playStartWatch?.cancel();
    _stallWatch?.cancel();
    _stallWatch = null;
    _playStartWatch = Timer(const Duration(seconds: 3), () {
      _playStartWatch = null;
      final state = _player.processingState;
      if (!_player.playing ||
          state == ProcessingState.idle ||
          state == ProcessingState.loading ||
          state == ProcessingState.buffering) {
        unawaited(recoverStart());
      }
    });
    if (!_player.playing) {
      unawaited(
        Future<void>.sync(_player.play).catchError((Object error) {
          _report('Playback start failed', error);
          return recoverStart();
        }),
      );
    }
  }

  Future<void> _loadSourcesWithRetry(
    List<AudioTrack> tracks, {
    required int initialIndex,
    required Duration initialPosition,
    required int token,
    bool retry = true,
  }) async {
    Future<void> load(List<AudioSource> sources, int index) async {
      if (token != _switchToken) {
        throw PlayerInterruptedException('A newer playback request took over');
      }
      await _player
          .setAudioSources(
            sources,
            initialIndex: index,
            initialPosition: initialPosition,
          )
          .timeout(const Duration(seconds: 6));
      if (_player.processingState != ProcessingState.ready &&
          _player.processingState != ProcessingState.completed) {
        await _player.processingStateStream
            .where(
              (state) =>
                  state == ProcessingState.ready ||
                  state == ProcessingState.completed,
            )
            .timeout(_startupCommandTimeout)
            .first;
      }
    }

    final sources = tracks.map(_toAudioSource).toList();
    try {
      await load(sources, initialIndex);
      return;
    } catch (_) {
      if (!retry || token != _switchToken) rethrow;
      // Reset the native decoder if opening or reactivating it failed.
      try {
        await _player.stop().timeout(const Duration(seconds: 3));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 120));
      try {
        await load(sources, initialIndex);
        return;
      } on PlayerInterruptedException {
        rethrow;
      } catch (_) {
        // Fallback: load just the tapped track so a single bad sibling file
        // cannot block playback.
        if (token == _switchToken && tracks.length > 1) {
          final single = tracks[initialIndex];
          await load([_toAudioSource(single)], 0);
          if (token != _switchToken) return;
          _tracks = [single];
          _pendingIndex = 0;
          queue.add([_toMediaItem(single)]);
          mediaItem.add(_toMediaItem(single));
          return;
        }
        rethrow;
      }
    }
  }

  Future<void> _waitForAudioPipelineReady({required bool isColdStart}) async {
    if (_player.processingState != ProcessingState.ready) {
      try {
        await _player.processingStateStream
            .firstWhere((s) => s == ProcessingState.ready)
            .timeout(Duration(milliseconds: isColdStart ? 260 : 120));
      } catch (_) {}
    }

    try {
      await _player.positionStream
          .firstWhere((pos) => pos > Duration.zero)
          .timeout(Duration(milliseconds: isColdStart ? 160 : 40));
    } catch (_) {}

    await Future<void>.delayed(Duration(milliseconds: isColdStart ? 20 : 5));
  }

  /// Mutes and pauses briefly around pipeline swaps/seeks so ExoPlayer doesn't
  /// emit an abrupt cold-start/buffer-flush click, pop, or residual artifact.
  Future<void> _switchCleanly(
    Future<void> Function(int token) action, {
    bool allowStartRecovery = true,
  }) async {
    final token = ++_switchToken;
    final isColdStart = !_hasLoadedAudio;

    if (_player.playing) {
      await _setStartupVolume(0.35);
      await Future<void>.delayed(const Duration(milliseconds: 8));
      if (token != _switchToken) return;
      await _setStartupVolume(0.0);
      await Future<void>.delayed(const Duration(milliseconds: 8));
      if (token != _switchToken) return;
      await _player.pause().timeout(_startupCommandTimeout);
    } else if (!isColdStart) {
      await _setStartupVolume(0.0);
    }
    if (token != _switchToken) return;

    try {
      await action(token);
      if (token != _switchToken) return;

      // Re-assert mute right after initializing/swapping the native AudioTrack
      // before starting playback so cold-start hardware initialization is silent.
      await _setStartupVolume(0.0);

      if (_eqDirty) {
        await _applyPendingEqualizer().timeout(_startupCommandTimeout);
      }
      if (token != _switchToken) return;

      if (_desiredPlaying) {
        await _launchPlayer(token, allowRecovery: allowStartRecovery);
        if (token != _switchToken) return;
        await _waitForAudioPipelineReady(isColdStart: isColdStart);
        if (token != _switchToken) return;

        for (final level in const [0.30, 0.70, 1.0]) {
          await _setStartupVolume(level);
          if (level < 1.0) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            if (token != _switchToken) return;
          }
        }
        if (!_player.playing && _desiredPlaying && token == _switchToken) {
          await _launchPlayer(token, allowRecovery: allowStartRecovery);
        }
      } else {
        await _setStartupVolume(1.0);
      }
    } catch (_) {
      if (token == _switchToken) {
        try {
          await _setStartupVolume(1.0);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Fast, race-free seek inside an already-loaded queue so spamming
  /// Next/Prev or tapping another song in the same album/playlist feels instant.
  Future<void> _seekInLoadedQueue(
    int targetIndex, {
    Duration position = Duration.zero,
    bool? resumePlayback,
  }) async {
    if (_tracks.isEmpty) return;
    final clampedIndex = targetIndex.clamp(0, _tracks.length - 1);
    if (!hasLoadedAudio) {
      await playTrackList(
        _tracks,
        initialIndex: clampedIndex,
        initialPosition: position,
        autoPlay: resumePlayback ?? _desiredPlaying,
        unshuffledSource: _unshuffledTracks,
      );
      return;
    }
    final token = ++_switchToken;
    final guardToken = ++_indexGuardToken;
    final shouldResume = resumePlayback ?? _desiredPlaying;
    _desiredPlaying = shouldResume;
    _suppressIndexEvents = true;
    _pendingIndex = clampedIndex;
    _lastObservedIndex = clampedIndex;
    _lastObservedPosition = position;
    if (clampedIndex < queue.value.length) {
      mediaItem.add(queue.value[clampedIndex]);
    }

    try {
      await _player
          .seek(position, index: clampedIndex)
          .timeout(const Duration(seconds: 3));
      if (token != _switchToken) return;
      if (_player.volume < 1.0) {
        await _setStartupVolume(1.0);
      }
      await _launchPlayer(token);
    } catch (error) {
      _report('Queue seek failed', error);
      if (token != _switchToken || _taskRemoval != null) return;
      _hasLoadedAudio = false;
      try {
        await _resetDecoder();
      } catch (_) {
        if (token == _switchToken && _taskRemoval == null) {
          _markLoadFailed(clampedIndex, position);
        }
        rethrow;
      }
      if (token != _switchToken || _taskRemoval != null) return;
      await _playTrackList(
        _tracks,
        initialIndex: clampedIndex,
        initialPosition: position,
        autoPlay: _desiredPlaying,
        unshuffledSource: _unshuffledTracks,
      );
    } finally {
      if (guardToken == _indexGuardToken) {
        _pendingIndex = null;
        _suppressIndexEvents = false;
      }
    }
  }

  Future<void> playTrackList(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
    List<AudioTrack>? unshuffledSource,
  }) => _playTrackList(
    tracks,
    initialIndex: initialIndex,
    initialPosition: initialPosition,
    autoPlay: autoPlay,
    unshuffledSource: unshuffledSource,
  );

  Future<void> _playTrackList(
    List<AudioTrack> tracks, {
    required int initialIndex,
    required Duration initialPosition,
    bool autoPlay = true,
    List<AudioTrack>? unshuffledSource,
    bool allowStartRecovery = true,
  }) async {
    if (tracks.isEmpty) return;
    final taskRemoval = _taskRemoval;
    if (taskRemoval != null) await taskRemoval;
    final decoderReset = _decoderReset;
    if (decoderReset != null) {
      try {
        await decoderReset;
      } catch (_) {
        // Loading a new source can still succeed after a failed reset.
      }
    }
    if (_loadFailed && decoderReset == null) {
      try {
        await _resetDecoder();
      } catch (_) {}
    }
    _loadFailed = false;
    _stoppedIndex = null;
    _stoppedPosition = null;
    _stallWatch?.cancel();
    _stallWatch = null;
    final clampedIndex = initialIndex.clamp(0, tracks.length - 1);
    _lastObservedIndex = clampedIndex;
    _lastObservedPosition = initialPosition;
    _unshuffledTracks = List<AudioTrack>.from(unshuffledSource ?? tracks);
    _desiredPlaying = autoPlay;

    if (hasLoadedAudio && _isSameTrackOrder(tracks)) {
      await _seekInLoadedQueue(
        clampedIndex,
        position: initialPosition,
        resumePlayback: autoPlay,
      );
      return;
    }

    final guardToken = ++_indexGuardToken;
    _suppressIndexEvents = true;
    _pendingIndex = clampedIndex;
    _queuedUpNextCount = 0;
    _lastObservedIndex = clampedIndex;
    _tracks = List<AudioTrack>.from(tracks);
    final loadToken = _switchToken + 1;
    final items = _tracks.map(_toMediaItem).toList();
    queue.add(items);
    mediaItem.add(items[clampedIndex]);

    try {
      if (hasLoadedAudio) {
        // Warm pipeline: swap sources directly without pausing, sleeping, or
        // waiting on position ticks so rapid track switching is instant.
        final token = ++_switchToken;
        if (_player.shuffleModeEnabled) {
          await _player
              .setShuffleModeEnabled(false)
              .timeout(_startupCommandTimeout);
        }
        await _loadSourcesWithRetry(
          tracks,
          initialIndex: clampedIndex,
          initialPosition: initialPosition,
          token: token,
        );
        if (token != _switchToken) return;
        if (_eqDirty) {
          await _applyPendingEqualizer().timeout(_startupCommandTimeout);
        }
        if (token != _switchToken) return;
        if (_player.volume < 1.0) {
          await _setStartupVolume(1.0);
        }
        await _launchPlayer(token, allowRecovery: allowStartRecovery);
      } else {
        await _switchCleanly((token) async {
          if (_player.shuffleModeEnabled) {
            await _player
                .setShuffleModeEnabled(false)
                .timeout(_startupCommandTimeout);
          }
          await _loadSourcesWithRetry(
            tracks,
            initialIndex: clampedIndex,
            initialPosition: initialPosition,
            token: token,
            retry: autoPlay,
          );
          if (token == _switchToken) _hasLoadedAudio = true;
        }, allowStartRecovery: allowStartRecovery);
      }
    } catch (error) {
      _report('Queue loading failed', error);
      if (guardToken == _indexGuardToken && loadToken == _switchToken) {
        _markLoadFailed(_pendingIndex ?? clampedIndex, initialPosition);
      }
      rethrow;
    } finally {
      if (guardToken == _indexGuardToken) {
        _pendingIndex = null;
        _suppressIndexEvents = false;
      }
    }
  }

  Future<void> playTrackAt(int index) async {
    final taskRemoval = _taskRemoval;
    if (taskRemoval != null) await taskRemoval;
    if (index < 0 || index >= _tracks.length) return;
    _desiredPlaying = true;
    await _seekInLoadedQueue(index, resumePlayback: true);
  }

  /// Refreshes metadata in the active queue & media notification without
  /// interrupting playback.
  void updateTracksMetadata(Map<String, AudioTrack> updatedById) {
    if (_tracks.isEmpty || updatedById.isEmpty) return;
    var changed = false;
    final nextTracks = <AudioTrack>[];
    for (final t in _tracks) {
      final replacement = updatedById[t.id];
      if (replacement != null) {
        nextTracks.add(replacement);
        changed = true;
      } else {
        nextTracks.add(t);
      }
    }
    if (!changed) return;
    _tracks = nextTracks;
    final items = _tracks.map(_toMediaItem).toList();
    queue.add(items);
    final idx = _player.currentIndex;
    if (idx != null && idx >= 0 && idx < items.length) {
      mediaItem.add(items[idx]);
    }
  }

  Future<void> addTrackToQueue(AudioTrack track) async {
    if (_tracks.isEmpty) {
      await playTrackList([track]);
      return;
    }
    final currentIdx =
        (_pendingIndex ?? _stoppedIndex ?? _player.currentIndex ?? 0).clamp(
          0,
          _tracks.length - 1,
        );
    final insertIdx = (currentIdx + 1 + _queuedUpNextCount).clamp(
      0,
      _tracks.length,
    );
    _tracks = List<AudioTrack>.from(_tracks)..insert(insertIdx, track);
    _queuedUpNextCount = (_queuedUpNextCount + 1).clamp(0, _tracks.length);
    queue.add(_tracks.map(_toMediaItem).toList());
    if (hasLoadedAudio) {
      await _player.insertAudioSource(insertIdx, _toAudioSource(track));
    }
  }

  Future<void> insertNextInQueue(AudioTrack track) async {
    if (_tracks.isEmpty) {
      await playTrackList([track]);
      return;
    }
    final currentIdx =
        (_pendingIndex ?? _stoppedIndex ?? _player.currentIndex ?? 0).clamp(
          0,
          _tracks.length - 1,
        );
    final insertIdx = (currentIdx + 1).clamp(0, _tracks.length);
    _tracks = List<AudioTrack>.from(_tracks)..insert(insertIdx, track);
    _queuedUpNextCount = (_queuedUpNextCount + 1).clamp(0, _tracks.length);
    queue.add(_tracks.map(_toMediaItem).toList());
    if (hasLoadedAudio) {
      await _player.insertAudioSource(insertIdx, _toAudioSource(track));
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= _tracks.length ||
        newIndex < 0 ||
        newIndex >= _tracks.length ||
        oldIndex == newIndex) {
      return;
    }

    final updated = List<AudioTrack>.from(_tracks);
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    _tracks = updated;
    if (_lastObservedIndex != null) {
      if (_lastObservedIndex == oldIndex) {
        _lastObservedIndex = newIndex;
      } else if (oldIndex < _lastObservedIndex! &&
          newIndex >= _lastObservedIndex!) {
        _lastObservedIndex = _lastObservedIndex! - 1;
      } else if (oldIndex > _lastObservedIndex! &&
          newIndex <= _lastObservedIndex!) {
        _lastObservedIndex = _lastObservedIndex! + 1;
      }
    }

    queue.add(_tracks.map(_toMediaItem).toList());
    await _player.moveAudioSource(oldIndex, newIndex);
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final currentIdx = currentIndex ?? 0;
    if (index > currentIdx && index <= currentIdx + _queuedUpNextCount) {
      _queuedUpNextCount = (_queuedUpNextCount - 1).clamp(0, _tracks.length);
    }
    final updated = List<AudioTrack>.from(_tracks)..removeAt(index);
    _tracks = updated;
    if (_lastObservedIndex != null) {
      if (index < _lastObservedIndex!) {
        _lastObservedIndex = _lastObservedIndex! - 1;
      } else if (_lastObservedIndex! >= _tracks.length) {
        _lastObservedIndex = _tracks.isEmpty ? null : _tracks.length - 1;
      }
    }
    queue.add(_tracks.map(_toMediaItem).toList());
    if (hasLoadedAudio) {
      await _player.removeAudioSourceAt(index);
    }
    if (_tracks.isEmpty) {
      _queuedUpNextCount = 0;
      _lastObservedIndex = null;
      _lastObservedPosition = null;
      mediaItem.add(null);
      await stop();
    }
  }

  Future<void> _handleQueueCompleted() async {
    final token = _switchToken;
    final attempt = _playStartAttempt;
    try {
      await _player.pause().timeout(_startupCommandTimeout);
      if (token == _switchToken && attempt == _playStartAttempt) {
        _lastObservedPosition = Duration.zero;
        await _player.seek(Duration.zero).timeout(_startupCommandTimeout);
      }
    } catch (_) {}
  }

  @override
  Future<void> play() async {
    _resumeAfterDisconnect = false;
    _pausedByInterruption = false;
    final taskRemoval = _taskRemoval;
    if (taskRemoval != null) await taskRemoval;
    if (_tracks.isEmpty) return;
    _desiredPlaying = true;
    // Source loading applies the latest play/pause intent when it finishes.
    if (_suppressIndexEvents) return;
    if (!hasLoadedAudio) {
      await playTrackList(
        _tracks,
        initialIndex: currentIndex ?? 0,
        initialPosition: livePosition,
        unshuffledSource: _unshuffledTracks,
      );
      return;
    }
    final token = _switchToken;
    final index = currentIndex ?? 0;
    final position = livePosition;
    try {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero).timeout(_startupCommandTimeout);
      }
      if (_player.volume < 1.0) await _setStartupVolume(1.0);
    } catch (_) {
      if (token != _switchToken || !_desiredPlaying) return;
      _markLoadFailed(index, position);
      await playTrackList(
        _tracks,
        initialIndex: index,
        initialPosition: position,
        unshuffledSource: _unshuffledTracks,
      );
      return;
    }
    if (!_desiredPlaying || token != _switchToken || _suppressIndexEvents) {
      return;
    }
    await _launchPlayer(token);
  }

  @override
  Future<void> pause() async {
    _pausedByInterruption = false;
    _resumeAfterDisconnect = false;
    _playStartWatch?.cancel();
    _playStartWatch = null;
    _stallWatch?.cancel();
    _stallWatch = null;
    _playStartAttempt++;
    _desiredPlaying = false;
    final index = currentIndex ?? 0;
    final position = livePosition;
    try {
      await _player.pause().timeout(_startupCommandTimeout);
    } catch (error) {
      _report('Pause failed', error);
      _markLoadFailed(index, position);
      rethrow;
    }
    if (!_desiredPlaying &&
        (_player.processingState == ProcessingState.loading ||
            _player.processingState == ProcessingState.buffering)) {
      playbackState.add(
        playbackState.value.copyWith(
          playing: false,
          processingState: _hasLoadedAudio
              ? AudioProcessingState.ready
              : AudioProcessingState.idle,
          updatePosition: livePosition,
          queueIndex: currentIndex,
        ),
      );
    }
  }

  @override
  Future<void> stop() async {
    _resumeAfterDisconnect = false;
    _pausedByInterruption = false;
    _playStartWatch?.cancel();
    _playStartWatch = null;
    _stallWatch?.cancel();
    _stallWatch = null;
    _playStartAttempt++;
    if (_tracks.isNotEmpty) {
      _stoppedIndex = _pendingIndex ?? currentIndex ?? 0;
      _stoppedPosition = livePosition;
    }
    _desiredPlaying = false;
    _hasLoadedAudio = false;
    ++_switchToken;
    ++_indexGuardToken;
    _pendingIndex = null;
    _suppressIndexEvents = false;
    try {
      await _player.stop().timeout(const Duration(seconds: 3));
    } catch (_) {
      // Publish the stopped state even if the native player is disconnected.
    }
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
      ),
    );
    mediaItem.add(null);
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() =>
      _taskRemoval ??= Future<void>.microtask(_finishTaskRemoval)
          .whenComplete(() => _taskRemoval = null);

  Future<void> _finishTaskRemoval() async {
    try {
      await onBeforeTaskRemoved?.call().timeout(const Duration(seconds: 2));
    } catch (_) {}
    await stop();
    await super.onTaskRemoved();
  }

  @override
  Future<void> seek(Duration position) async {
    // Covers system media controls and headset commands as well as the UI.
    final token = ++_historySeekToken;
    final trackId = currentTrack?.id;
    onHistorySeek?.call(null);
    try {
      _lastObservedPosition = position;
      await _player.seek(position);
    } finally {
      if (token == _historySeekToken) {
        onHistorySeek?.call(
          currentTrack?.id == trackId ? livePosition : Duration.zero,
        );
      }
    }
  }

  @override
  Future<void> skipToNext() async {
    if (_tracks.isEmpty) return;
    final baseIdx = _pendingIndex ?? _player.currentIndex ?? 0;
    final nextIdx = (baseIdx + 1) < _tracks.length ? baseIdx + 1 : 0;
    await _seekInLoadedQueue(nextIdx);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_tracks.isEmpty) return;
    final baseIdx = _pendingIndex ?? _player.currentIndex ?? 0;
    if (_pendingIndex == null &&
        _player.position > const Duration(seconds: 3)) {
      await _seekInLoadedQueue(baseIdx, position: Duration.zero);
      return;
    }
    final prevIdx = baseIdx > 0 ? baseIdx - 1 : 0;
    await _seekInLoadedQueue(prevIdx);
  }

  @override
  Future<void> skipToQueueItem(int index) => playTrackAt(index);

  void setShuffleFlagOnly(bool enabled) {
    if (_shuffleEnabled == enabled) return;
    _shuffleEnabled = enabled;
    _shuffleModeController.add(enabled);
    playbackState.add(
      playbackState.value.copyWith(
        shuffleMode: enabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    if (_shuffleEnabled == enabled) return;
    _shuffleEnabled = enabled;
    _shuffleModeController.add(enabled);
    playbackState.add(
      playbackState.value.copyWith(
        shuffleMode: enabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );

    if (!_hasLoadedAudio || _tracks.length <= 1) return;

    final currentIdx = (_player.currentIndex ?? 0).clamp(0, _tracks.length - 1);
    final oldLen = _tracks.length;
    if (currentIdx + 1 >= oldLen) return;

    // Only reorder upcoming tracks (strictly after currentIdx) so currentIndex
    // never shifts and the active track never jumps or interrupts playback.
    if (enabled) {
      if (_unshuffledTracks.isEmpty) {
        _unshuffledTracks = List<AudioTrack>.from(_tracks);
      }
      final upcoming = _tracks.sublist(currentIdx + 1)..shuffle(Random());
      final kept = _tracks.sublist(0, currentIdx + 1);
      _tracks = [...kept, ...upcoming];
      try {
        await _player.removeAudioSourceRange(currentIdx + 1, oldLen);
        await _player.addAudioSources(upcoming.map(_toAudioSource).toList());
        queue.add(_tracks.map(_toMediaItem).toList());
      } catch (_) {}
    } else if (_unshuffledTracks.isNotEmpty) {
      final kept = _tracks.sublist(0, currentIdx + 1);
      final keptIds = kept.map((t) => t.id).toSet();
      final upcoming = _unshuffledTracks
          .where((t) => !keptIds.contains(t.id))
          .toList();
      _tracks = [...kept, ...upcoming];
      try {
        await _player.removeAudioSourceRange(currentIdx + 1, oldLen);
        if (upcoming.isNotEmpty) {
          await _player.addAudioSources(upcoming.map(_toAudioSource).toList());
        }
        queue.add(_tracks.map(_toMediaItem).toList());
      } catch (_) {}
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    switch (repeatMode) {
      case AudioServiceRepeatMode.none:
        await _player.setLoopMode(LoopMode.off);
      case AudioServiceRepeatMode.one:
        await _player.setLoopMode(LoopMode.one);
      case AudioServiceRepeatMode.all:
      case AudioServiceRepeatMode.group:
        await _player.setLoopMode(LoopMode.all);
    }
  }

  Future<void> configureEqualizer({
    required bool enabled,
    required List<double> gainsDb,
  }) async {
    _eqEnabled = enabled;
    _eqGains = List<double>.from(gainsDb);
    if (enabled || _eqHasBeenEnabled) {
      _eqDirty = true;
    }
    if (enabled) {
      _eqHasBeenEnabled = true;
    }
    if (_androidEqualizer == null || !_hasLoadedAudio || !_eqDirty) return;
    await _applyPendingEqualizer();
  }

  Future<void> _applyPendingEqualizer() async {
    final eq = _androidEqualizer;
    if (!_eqDirty || eq == null || !_hasLoadedAudio) return;
    try {
      await eq.setEnabled(_eqEnabled).timeout(const Duration(seconds: 2));
      if (_eqEnabled) {
        final params = await eq.parameters.timeout(const Duration(seconds: 2));
        final bands = params.bands;
        for (var i = 0; i < bands.length && i < _eqGains.length; i++) {
          final clamped = _eqGains[i].clamp(
            params.minDecibels,
            params.maxDecibels,
          );
          await bands[i].setGain(clamped);
        }
      }
      _eqDirty = false;
    } catch (_) {
      // Ignore EQ errors before audio session initialization or on unsupported devices.
    }
  }

  void setSleepTimerMinutes(int minutes) {
    _clearSleepTimerInternal();
    if (minutes <= 0) return;

    _sleepMode = SleepTimerMode.minutes;
    _sleepRemaining = Duration(minutes: minutes);
    _sleepRemainingController.add(_sleepRemaining);

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final current = _sleepRemaining;
      if (current == null) {
        _clearSleepTimerInternal();
        return;
      }
      final next = current - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        _clearSleepTimerInternal();
        pause();
      } else {
        _sleepRemaining = next;
        _sleepRemainingController.add(_sleepRemaining);
      }
    });
  }

  void setSleepEndOfTrack() {
    _clearSleepTimerInternal();
    _sleepMode = SleepTimerMode.endOfTrack;
    _applyOutput();
    _lastCompletedIndex = _player.currentIndex;
    _sleepRemainingController.add(null);
  }

  void cancelSleepTimer() {
    _clearSleepTimerInternal();
  }

  void _clearSleepTimerInternal() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepMode = SleepTimerMode.off;
    _applyOutput();
    _sleepRemaining = null;
    _lastCompletedIndex = null;
    _sleepRemainingController.add(null);
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    final repeatMode = switch (_player.loopMode) {
      LoopMode.off => AudioServiceRepeatMode.none,
      LoopMode.one => AudioServiceRepeatMode.one,
      LoopMode.all => AudioServiceRepeatMode.all,
    };

    final shuffleMode = _shuffleEnabled
        ? AudioServiceShuffleMode.all
        : AudioServiceShuffleMode.none;

    final isActuallyPlaying =
        _player.playing && _player.processingState != ProcessingState.completed;
    final rawState = _player.processingState;
    final effectiveProcessingState =
        (!_desiredPlaying &&
                !_suppressIndexEvents &&
                !_player.playing &&
                (rawState == ProcessingState.loading ||
                    rawState == ProcessingState.buffering))
            ? (_hasLoadedAudio
                  ? AudioProcessingState.ready
                  : AudioProcessingState.idle)
            : const {
                ProcessingState.idle: AudioProcessingState.idle,
                ProcessingState.loading: AudioProcessingState.loading,
                ProcessingState.buffering: AudioProcessingState.buffering,
                ProcessingState.ready: AudioProcessingState.ready,
                ProcessingState.completed: AudioProcessingState.completed,
              }[rawState]!;

    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (isActuallyPlaying) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: effectiveProcessingState,
      playing: isActuallyPlaying,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
      repeatMode: repeatMode,
      shuffleMode: shuffleMode,
    );
  }

  Future<void> disposeHandler() async {
    _playStartWatch?.cancel();
    _playStartWatch = null;
    _stallWatch?.cancel();
    _stallWatch = null;
    _playStartAttempt++;
    await _noisySubscription?.cancel();
    await _deviceSubscription?.cancel();
    await _interruptionSubscription?.cancel();
    _sleepTimer?.cancel();
    await _sleepRemainingController.close();
    await _shuffleModeController.close();
    await _player.dispose();
  }
}
