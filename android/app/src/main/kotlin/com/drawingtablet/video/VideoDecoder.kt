package com.drawingtablet.video

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import com.drawingtablet.network.VideoPacket
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.nio.ByteBuffer

private const val TAG = "VideoDecoder"
private const val MIME_TYPE = "video/avc"
private const val RETRY_DELAY_NS = 500_000_000L
private val START_CODE = byteArrayOf(0, 0, 0, 1)

/**
 * Hardware H.264 video decoder using MediaCodec.
 */
class VideoDecoder(private val onKeyframeNeeded: () -> Unit) {
    private val lock = Any()
    private var codec: MediaCodec? = null
    private var surface: Surface? = null
    private var decodeJob: Job? = null
    private val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())

    private var width: Int = 1920
    private var height: Int = 1080
    private var waitingForKeyframe = true
    private var lastFailureTime: Long? = null
    private var framesRendered = 0

    // FPS tracking – updated once per second inside decode()
    private var fpsFrameCount = 0
    private var lastFpsTime = System.nanoTime()
    private val _fps = MutableStateFlow(0)
    val fps: StateFlow<Int> = _fps

    fun start(width: Int, height: Int, surface: Surface, packets: Channel<VideoPacket>) {
        decodeJob?.cancel()
        synchronized(lock) {
            releaseCodec()
            this.width = width
            this.height = height
            this.surface = surface
            lastFailureTime = null
        }
        decodeJob = scope.launch {
            for (packet in packets) {
                ensureActive()
                decode(packet)
            }
        }
    }

    private fun decode(packet: VideoPacket) {
        synchronized(lock) {
            val surface = surface ?: return
            if (waitingForKeyframe) {
                if (!packet.isKeyframe) return
                if (codec == null && !createCodec(packet, surface)) return
                waitingForKeyframe = false
            }
            queueAndDrain(packet)
        }
    }

    private fun createCodec(keyframe: VideoPacket, surface: Surface): Boolean {
        val sinceFailure = lastFailureTime?.let { System.nanoTime() - it }
        if (sinceFailure != null && sinceFailure < RETRY_DELAY_NS) return false

        val (sps, pps) = extractH264Csd(keyframe.data)
        if (sps == null || pps == null) {
            Log.w(TAG, "No SPS/PPS in keyframe seq=${keyframe.sequence}")
            return false
        }

        val format = MediaFormat.createVideoFormat(MIME_TYPE, width, height).apply {
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1024 * 1024)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            setByteBuffer("csd-0", ByteBuffer.wrap(sps))
            setByteBuffer("csd-1", ByteBuffer.wrap(pps))
        }

        return try {
            val created = MediaCodec.createDecoderByType(MIME_TYPE)
            codec = created
            created.configure(format, surface, null, 0)
            created.start()
            Log.i(TAG, "Decoder ${created.name} started: ${width}x${height}")
            true
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start decoder", e)
            recover()
            false
        }
    }

    private fun recover() {
        releaseCodec()
        lastFailureTime = System.nanoTime()
        onKeyframeNeeded()
    }

    private fun releaseCodec() {
        try {
            codec?.release()
        } catch (e: Exception) {
            Log.w(TAG, "Release failed", e)
        }
        codec = null
        waitingForKeyframe = true
    }

    private fun queueAndDrain(packet: VideoPacket) {
        val codec = codec ?: return

        try {
            // Get input buffer
            val inputIndex = codec.dequeueInputBuffer(10000) // 10ms timeout
            if (inputIndex < 0) {
                Log.w(TAG, "No input buffer available for seq=${packet.sequence}")
                return
            }

            val inputBuffer = codec.getInputBuffer(inputIndex) ?: return
            inputBuffer.clear()
            inputBuffer.put(packet.data)

            val flags = if (packet.isKeyframe) {
                MediaCodec.BUFFER_FLAG_KEY_FRAME
            } else {
                0
            }

            codec.queueInputBuffer(
                inputIndex,
                0,
                packet.data.size,
                packet.timestamp,
                flags
            )

            // Drain all available output buffers
            val bufferInfo = MediaCodec.BufferInfo()
            var outputIndex = codec.dequeueOutputBuffer(bufferInfo, 0)

            while (outputIndex != MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (outputIndex >= 0) {
                    codec.releaseOutputBuffer(outputIndex, true) // Render to surface
                    framesRendered++
                    fpsFrameCount++

                    // Update FPS once per second
                    val now = System.nanoTime()
                    if (now - lastFpsTime >= 1_000_000_000L) {
                        _fps.value = fpsFrameCount
                        fpsFrameCount = 0
                        lastFpsTime = now
                    }

                    if (framesRendered <= 5 || framesRendered % 60 == 0) {
                        Log.i(TAG, "Rendered frame #$framesRendered pts=${bufferInfo.presentationTimeUs} fps=${_fps.value}")
                    }
                } else if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    Log.i(TAG, "Output format changed: ${codec.outputFormat}")
                    // Continue draining – do NOT exit the loop here
                }
                outputIndex = codec.dequeueOutputBuffer(bufferInfo, 0)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Decode error at seq=${packet.sequence}", e)
            recover()
        }
    }

    fun stop() {
        decodeJob?.cancel()
        synchronized(lock) {
            surface = null
            releaseCodec()
        }
    }

    fun close() {
        stop()
        scope.cancel()
    }
}

/**
 * Extracts H.264 SPS and PPS NAL units from a byte array containing H.264 byte-stream data.
 * Assumes NAL units are prefixed with start codes (0x00000001 or 0x000001).
 */
fun extractH264Csd(data: ByteArray): Pair<ByteArray?, ByteArray?> {
    var sps: ByteArray? = null
    var pps: ByteArray? = null

    var i = 0
    while (i < data.size - 4) {
        // Look for NAL unit start code (0x00 0x00 0x00 0x01 or 0x00 0x00 0x01)
        if (data[i].toInt() == 0x00 && data[i + 1].toInt() == 0x00) {
            var nalStart = -1
            if (data[i + 2].toInt() == 0x01) {
                nalStart = i + 3
            } else if (data[i + 2].toInt() == 0x00 && data[i + 3].toInt() == 0x01) {
                nalStart = i + 4
            }

            if (nalStart != -1 && nalStart < data.size) {
                val nalType = data[nalStart].toInt() and 0x1F

                // Find the end of the current NAL unit (next start code or end of data)
                var nalEnd = data.size
                for (j in nalStart until data.size - 3) {
                    if (data[j].toInt() == 0x00 && data[j + 1].toInt() == 0x00 && data[j + 2].toInt() == 0x01) {
                        nalEnd = j
                        break
                    }
                    if (data[j].toInt() == 0x00 && data[j + 1].toInt() == 0x00 && data[j + 2].toInt() == 0x00 && data[j + 3].toInt() == 0x01) {
                        nalEnd = j
                        break
                    }
                }

                val nalUnit = START_CODE + data.copyOfRange(nalStart, nalEnd)

                when (nalType) {
                    7 -> sps = nalUnit // SPS
                    8 -> pps = nalUnit // PPS
                }

                if (sps != null && pps != null) {
                    return Pair(sps, pps)
                }
                i = nalEnd // Move to the next NAL unit
                continue
            }
        }
        i++
    }
    return Pair(sps, pps)
}
