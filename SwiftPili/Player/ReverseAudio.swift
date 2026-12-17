import AVFoundation

/// Place samples by presentation time so partial packets at the segment boundaries
/// are clipped once, and channels from the same instant always stay together.
enum ReversePCM {
    static let rate = EngineAudioRenderer.engineSampleRate
    static let seamOverlapFrames = 192 // 4 ms at 48 kHz
    static let edgeFadeFrames = 96     // 2 ms at 48 kHz

    static func buffer(from lower: Double, to upper: Double, frames: [MediaAudioFrame]) throws -> AVAudioPCMBuffer {
        let length = ((upper - lower) * rate).rounded()
        guard lower.isFinite, length >= 1, length <= rate * 2,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let channels = buffer.floatChannelData else {
            throw MediaEngineError.decodeFailed("Invalid reverse audio interval")
        }
        let count = Int(length)
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 { channels[channel].initialize(repeating: 0, count: count) }
        var cursor: Int?
        for frame in frames {
            guard frame.sampleRate == rate, frame.channelCount == 2, frame.pts.isFinite else {
                throw MediaEngineError.decodeFailed("Unexpected PCM format in reverse playback")
            }
            let samples = frame.pcm.count / (2 * MemoryLayout<Float>.size)
            guard samples > 0 else { continue }
            let ptsOffset = Int(((frame.pts - lower) * rate).rounded())
            // Keep contiguous decoded/resampled frames sample-locked to avoid 1-sample zero spikes
            // when fractional source packet durations (e.g. 44.1 kHz → 48 kHz) round across boundaries.
            let offset: Int
            if let current = cursor, abs(ptsOffset - current) <= max(64, samples / 4) {
                offset = current
            } else {
                offset = ptsOffset
            }
            cursor = offset + samples
            guard offset < count, offset + samples > 0 else { continue }
            frame.pcm.withUnsafeBytes { bytes in
                let pcm = bytes.bindMemory(to: Float.self)
                for i in max(0, -offset)..<min(samples, count - offset) {
                    let destination = count - 1 - (offset + i)
                    channels[0][destination] = pcm[2 * i]
                    channels[1][destination] = pcm[2 * i + 1]
                }
            }
        }
        return buffer
    }

    static func crossfadeHead(of buffer: AVAudioPCMBuffer, withTail tail: AVAudioPCMBuffer) {
        let fade = min(Int(buffer.frameLength), Int(tail.frameLength))
        guard fade > 0, let dst = buffer.floatChannelData, let src = tail.floatChannelData else { return }
        let denom = Float(fade)
        for i in 0..<fade {
            let w = Float(i) / denom
            let inv = 1 - w
            dst[0][i] = src[0][i] * inv + dst[0][i] * w
            dst[1][i] = src[1][i] * inv + dst[1][i] * w
        }
    }

    static func applyFadeIn(_ buffer: AVAudioPCMBuffer, frames: Int = edgeFadeFrames) {
        let fade = min(Int(buffer.frameLength), frames)
        guard fade > 1, let channels = buffer.floatChannelData else { return }
        let denom = Float(fade)
        for i in 0..<fade {
            let w = Float(i) / denom
            channels[0][i] *= w
            channels[1][i] *= w
        }
    }

    static func applyFadeOut(_ buffer: AVAudioPCMBuffer, frames: Int = edgeFadeFrames) {
        let total = Int(buffer.frameLength)
        let fade = min(total, frames)
        guard fade > 1, let channels = buffer.floatChannelData else { return }
        let denom = Float(fade)
        let start = total - fade
        for i in 0..<fade {
            let w = Float(fade - 1 - i) / denom
            channels[0][start + i] *= w
            channels[1][start + i] *= w
        }
    }
}

@MainActor
final class ReverseAudioOutput {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var scheduled: Double = 0
    private var gap: Double = 0
    private var started: Double?

    var volume: Float {
        get { player.volume }
        set { player.volume = min(1, max(0, newValue)) }
    }

    var elapsed: Double? {
        guard let started else { return nil }
        let wall = max(0, CACurrentMediaTime() - started)
        if let render = player.lastRenderTime, render.isSampleTimeValid,
           let time = player.playerTime(forNodeTime: render),
           time.isSampleTimeValid, time.sampleRate > 0, time.sampleTime > 0 {
            let sampleElapsed = Double(time.sampleTime) / time.sampleRate
            if wall - sampleElapsed <= 0.5 {
                return max(0, sampleElapsed - gap)
            }
        }
        return max(0, wall - gap)
    }

    func enqueue(_ buffer: AVAudioPCMBuffer) throws {
        if let elapsed {
            gap += max(0, elapsed - scheduled)
        } else {
            if player.engine == nil {
                engine.attach(player)
            }
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            try engine.start()
        }
        player.scheduleBuffer(buffer)
        scheduled += Double(buffer.frameLength) / buffer.format.sampleRate
        if started == nil {
            player.play()
            started = CACurrentMediaTime()
        }
    }

    func stop() {
        if player.isPlaying { player.stop() }
        if engine.isRunning { engine.stop() }
        if started != nil {
            engine.reset()
            started = nil
        }
        scheduled = 0
        gap = 0
    }
}
