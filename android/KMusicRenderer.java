package com.ryanheise.just_audio;

import android.content.Context;
import android.os.Handler;
import androidx.media3.common.*;
import androidx.media3.common.audio.*;
import androidx.media3.exoplayer.*;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import io.flutter.plugin.common.*;
import java.nio.ByteBuffer;
import java.util.*;

final class KMusicRenderer extends DefaultRenderersFactory {
    private static volatile boolean mono;
    private static volatile int fadeMs;
    private static final Set<KMusicRenderer> active = new HashSet<>();
    private final Context context;
    private ExoPlayer main, incoming;
    private MediaItem target;
    private float original;
    private boolean handingOff;
    private final Runnable finishHandoff = () -> {
        if (handingOff) {
            cancel();
            schedule();
        }
    };
    private final Handler handler = new Handler(android.os.Looper.getMainLooper());

    KMusicRenderer(Context context) {
        super(context);
        this.context = context.getApplicationContext();
    }

    static void register(BinaryMessenger messenger) {
        new MethodChannel(messenger, "kmusic/output").setMethodCallHandler((call, result) -> {
            mono = Boolean.TRUE.equals(call.argument("mono"));
            Number fadeArg = call.argument("fade");
            fadeMs = 1000 * (fadeArg != null ? fadeArg.intValue() : 0);
            for (KMusicRenderer renderer : active) renderer.schedule();
            result.success(null);
        });
    }

    @Override protected AudioSink buildAudioSink(Context context, boolean floats, boolean params) {
        try {
            DefaultAudioSink.Builder builder = new DefaultAudioSink.Builder(context)
                .setEnableFloatOutput(floats)
                .setEnableAudioTrackPlaybackParams(params);
            builder.setAudioProcessors(new AudioProcessor[]{new Mono()});
            return builder.build();
        } catch (RuntimeException | LinkageError error) {
            android.util.Log.w("KMusic", "Using default audio sink", error);
            return super.buildAudioSink(context, floats, params);
        }
    }

    static final class Mono extends BaseAudioProcessor {
        @Override protected AudioFormat onConfigure(AudioFormat format) {
            return format.encoding == C.ENCODING_PCM_16BIT && format.channelCount == 2
                ? format : AudioFormat.NOT_SET;
        }

        @Override public void queueInput(ByteBuffer input) {
            int remaining = input.remaining();
            if (remaining == 0) return;
            ByteBuffer output = replaceOutputBuffer(remaining);
            if (!mono) output.put(input);
            else {
                while (input.remaining() >= 4) {
                    short sample = (short) ((input.getShort() + input.getShort()) / 2);
                    output.putShort(sample).putShort(sample);
                }
                if (input.hasRemaining()) output.put(input);
            }
            output.flip();
        }
    }

    void attach(ExoPlayer player) {
        main = player;
        active.add(this);
        player.addListener(new Player.Listener() {
            @Override public void onIsPlayingChanged(boolean playing) { schedule(); }
            @Override public void onPlayWhenReadyChanged(boolean ready, int reason) {
                if (!ready && handingOff) cancel();
            }
            @Override public void onPositionDiscontinuity(Player.PositionInfo oldPos,
                    Player.PositionInfo newPos, int reason) {
                if (incoming == null) return;
                if (handingOff) {
                    if (reason != Player.DISCONTINUITY_REASON_SEEK ||
                            !target.equals(main.getCurrentMediaItem())) cancel();
                    return;
                }
                long heard = incoming.getCurrentPosition();
                boolean advanced = reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION &&
                    target != null && target.equals(main.getCurrentMediaItem());
                if (!advanced || heard <= 0 || !main.getPlayWhenReady() || !incoming.isPlaying()) {
                    cancel();
                    return;
                }
                // Keep the already audible decoder running during the seek.
                handingOff = true;
                handler.removeCallbacksAndMessages(null);
                main.setVolume(0);
                incoming.setVolume(original);
                handler.postDelayed(finishHandoff, 350);
                main.seekTo(heard);
                handler.post(() -> {
                    if (handingOff && main.isPlaying()) finishHandoff.run();
                });
            }
        });
    }

    void detach() {
        active.remove(this);
        handler.removeCallbacksAndMessages(null);
        cancel();
    }

    private void cancel() {
        handingOff = false;
        handler.removeCallbacks(finishHandoff);
        if (incoming == null) return;
        ExoPlayer other = incoming;
        incoming = null;
        other.release();
        if (main != null) main.setVolume(original);
    }

    private void schedule() {
        if (handingOff) {
            if (fadeMs == 0 || !main.getPlayWhenReady()) cancel();
            else if (main.isPlaying()) finishHandoff.run();
            return;
        }
        handler.removeCallbacksAndMessages(null);
        if (main == null || !main.isPlaying() || fadeMs == 0) { cancel(); return; }
        handler.post(this::tick);
    }

    private void tick() {
        if (main == null || !main.isPlaying() || fadeMs == 0) { cancel(); return; }
        int next = main.getNextMediaItemIndex();
        long duration = main.getDuration();
        long left = duration - main.getCurrentPosition();
        long window = Math.min(fadeMs, duration / 2);
        if (next < 0 || next == main.getCurrentMediaItemIndex() ||
            main.getRepeatMode() == Player.REPEAT_MODE_ONE || window <= 0 ||
            left > window + 750 || main.getPlayerError() != null) {
            cancel();
            handler.postDelayed(this::tick, next < 0 || window <= 0 ? 1000 : Math.max(60, Math.min(1000, left - window - 700)));
            return;
        }
        MediaItem item = main.getMediaItemAt(next);
        if (!item.equals(target)) cancel();
        if (incoming == null && left > 150 && main.getVolume() > 0 && item.localConfiguration != null) {
            target = item;
            original = main.getVolume();
            incoming = new ExoPlayer.Builder(context, new KMusicRenderer(context)).build();
            int sessionId = main.getAudioSessionId();
            if (sessionId > 0) incoming.setAudioSessionId(sessionId);
            incoming.setAudioAttributes(main.getAudioAttributes(), false);
            incoming.setVolume(0);
            incoming.setMediaItem(item);
            incoming.prepare();
        }
        if (incoming != null && incoming.getDuration() > 0)
            window = Math.min(window, incoming.getDuration() / 2);
        if (incoming != null && left <= window && window > 0) {
            if (incoming.getPlayerError() != null || (incoming.getPlayWhenReady() && !incoming.isPlaying())) {
                main.setVolume(original);
            } else {
                if (!incoming.getPlayWhenReady()) incoming.play();
                if (incoming.isPlaying()) {
                    float fraction = Math.max(0, Math.min(1, 1f - (float)left / window));
                    incoming.setVolume(original * fraction);
                    main.setVolume(original * (1 - fraction));
                }
            }
        }
        handler.postDelayed(this::tick, Math.max(30, Math.min(500, left - window)));
    }
}
