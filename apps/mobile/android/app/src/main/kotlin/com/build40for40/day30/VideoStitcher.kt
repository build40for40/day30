package com.build40for40.day30

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.roundToLong

/** Joins takes into one 1080 by 1920 H.264 MP4 at 30fps for the Dart `MethodChannelVideoStitcher`. */
@OptIn(markerClass = [UnstableApi::class])
class VideoStitcher private constructor(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "day30/video_stitcher"
        private const val WIDTH = 1080
        private const val HEIGHT = 1920
        private const val FRAME_RATE = 30f
        private const val PROGRESS_INTERVAL_MS = 200L

        fun register(context: Context, messenger: BinaryMessenger) {
            val channel = MethodChannel(messenger, CHANNEL)
            channel.setMethodCallHandler(VideoStitcher(context.applicationContext, channel))
        }
    }

    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "stillVideo") {
            stillVideo(call, result)
            return
        }
        if (call.method != "stitch") {
            result.notImplemented()
            return
        }
        val id = call.argument<Int>("id")
        val clips = call.argument<List<Map<String, Any?>>>("clips")
        val outputPath = call.argument<String>("outputPath")
        val withAudio = call.argument<Boolean>("withAudio") ?: true
        val items = clips?.map { clip -> (clip["path"] as? String)?.let { editedItem(it, clip["seconds"] as? Number) } }
        if (id == null || outputPath == null || items.isNullOrEmpty() || items.any { it == null }) {
            result.error("stitch_failed", "The stitch call's arguments didn't make sense", null)
            return
        }
        val takes = items.filterNotNull()
        val sequence =
            if (withAudio) EditedMediaItemSequence.withAudioAndVideoFrom(takes)
            else EditedMediaItemSequence.withVideoFrom(takes)
        val composition = Composition.Builder(sequence)
            .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
            .build()
        startJob(id, outputPath, result, composition)
    }

    private fun stillVideo(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val outputPath = call.argument<String>("outputPath")
        val duration = call.argument<Number>("durationMs")?.toLong()
        if (path == null || outputPath == null || duration == null || duration <= 0) {
            result.error("stitch_failed", "Invalid photo or duration", null)
            return
        }
        val image = MediaItem.Builder()
            .setUri(Uri.fromFile(File(path)))
            .setImageDurationMs(duration)
            .build()
        val item = EditedMediaItem.Builder(image)
            .setFrameRate(FRAME_RATE.toInt())
            .setEffects(Effects(listOf(), listOf(portraitCrop())))
            .build()
        val composition = Composition.Builder(
            EditedMediaItemSequence.withVideoFrom(listOf(item)),
        ).build()
        startJob(null, outputPath, result, composition)
    }

    private fun startJob(
        id: Int?,
        outputPath: String,
        result: MethodChannel.Result,
        composition: Composition,
    ) {
        File(outputPath).delete()
        try {
            Job(id, outputPath, result).start(composition)
        } catch (error: RuntimeException) {
            File(outputPath).delete()
            result.error("stitch_failed", error.message ?: "The export failed", null)
        }
    }

    private fun portraitCrop() = Presentation.createForWidthAndHeight(
        WIDTH, HEIGHT, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP,
    )

    private fun editedItem(path: String, seconds: Number?): EditedMediaItem {
        val clipping = MediaItem.ClippingConfiguration.Builder()
        if (seconds != null) clipping.setEndPositionMs((seconds.toDouble() * 1000).roundToLong())
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.fromFile(File(path)))
            .setClippingConfiguration(clipping.build())
            .build()
        return EditedMediaItem.Builder(mediaItem)
            .setEffects(
                Effects(
                    listOf(),
                    listOf(
                        FrameDropEffect.createDefaultFrameDropEffect(FRAME_RATE),
                        portraitCrop(),
                    ),
                ),
            )
            .build()
    }

    private inner class Job(
        private val id: Int?,
        private val outputPath: String,
        private val result: MethodChannel.Result,
    ) : Transformer.Listener, Runnable {
        private val progress = ProgressHolder()
        private val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(this)
            .build()

        fun start(composition: Composition) {
            transformer.start(composition, outputPath)
            if (id != null) main.post(this)
        }

        override fun run() {
            if (transformer.getProgress(progress) == Transformer.PROGRESS_STATE_AVAILABLE) {
                report(progress.progress / 100.0)
            }
            main.postDelayed(this, PROGRESS_INTERVAL_MS)
        }

        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
            main.removeCallbacks(this)
            report(1.0)
            result.success(outputPath)
        }

        override fun onError(
            composition: Composition,
            exportResult: ExportResult,
            exportException: ExportException,
        ) {
            main.removeCallbacks(this)
            File(outputPath).delete()
            result.error("stitch_failed", exportException.message ?: "The export failed", null)
        }

        private fun report(fraction: Double) {
            if (id != null) {
                channel.invokeMethod("progress", mapOf("id" to id, "fraction" to fraction))
            }
        }
    }
}
