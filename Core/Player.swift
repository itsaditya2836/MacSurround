import Foundation

/// Holds received audio and hands it to the sound hardware at the right moment.
///
/// The hardware's sample clock never runs at exactly the right speed, so the player reads slightly faster or
/// slower than normal to stay on time. The change is at most 0.2%, too small to hear.
public final class Player: @unchecked Sendable {
    private static let blocks = 512
    private static let fadeFrames = 64

    private let lock = Lock()
    private let audio: UnsafeMutablePointer<Float>
    private let tags: UnsafeMutablePointer<Int64>

    private var session: UInt32 = 0
    private var hasAudio = false
    private var rate = 48_000.0
    private var anchorFrame: Int64 = 0
    private var anchorTime: Int64 = 0
    private var newest: Int64 = -1

    private var playing = false
    private var position = 0.0
    private var gain: Float = 0
    private var lastBlock: Int64 = -1

    private var missing: UInt32 = 0
    private var late: UInt32 = 0
    private var errorFrames = 0.0

    public init() {
        audio = .allocate(capacity: Player.blocks * framesPerBlock * 2)
        audio.initialize(repeating: 0, count: Player.blocks * framesPerBlock * 2)
        tags = .allocate(capacity: Player.blocks)
        tags.initialize(repeating: -1, count: Player.blocks)
    }

    deinit {
        audio.deallocate()
        tags.deallocate()
    }

    public func reset() { lock.sync { clear() } }

    private func clear() {
        tags.update(repeating: -1, count: Player.blocks)
        hasAudio = false
        playing = false
        newest = -1
        lastBlock = -1
        gain = 0
        missing = 0
        late = 0
        errorFrames = 0
    }

    public func insert(_ block: AudioBlock) {
        guard block.samples.count == framesPerBlock * 2, block.index >= 0 else { return }
        lock.sync {
            if !hasAudio || block.session != session {
                clear()
                session = block.session
                hasAudio = true
            }
            // Packets can arrive out of order or twice. Ignore copies and anything too old to keep.
            guard block.index > newest - Int64(Player.blocks) else { return }
            let slot = Int(block.index % Int64(Player.blocks))
            guard tags[slot] != block.index else { return }

            if playing, Double((block.index + 1) * Int64(framesPerBlock)) <= position { late &+= 1 }
            let base = audio + slot * framesPerBlock * 2
            for i in 0..<(framesPerBlock * 2) { base[i] = Float(block.samples[i]) / 32_768 }
            tags[slot] = block.index

            if block.index > newest {
                newest = block.index
                rate = Double(block.sampleRate)
                anchorFrame = block.index * Int64(framesPerBlock)
                anchorTime = block.playTime
            }
        }
    }

    /// Fills `out` with interleaved stereo.
    /// - Parameter sourceTime: when the first frame will be heard, on the source Mac's clock. Nil gives silence.
    public func render(into out: UnsafeMutablePointer<Float>, frames: Int, deviceRate: Double, sourceTime: Int64?) {
        lock.lock()
        defer { lock.unlock() }

        guard hasAudio, let sourceTime else {
            for i in 0..<(frames * 2) { out[i] = 0 }
            playing = false
            gain = 0
            return
        }

        let target = Double(anchorFrame) + Double(sourceTime - anchorTime) * rate / 1e9
        var error = target - position
        let isFar = abs(error) > rate * 0.005
        // Fades out first, so changing the delay never clicks. The jump follows the next time, in silence.
        let leaving = playing && isFar && gain > 0
        if leaving {
            error = 0
        } else if !playing || isFar {
            // Too far away to catch up gently: jump, and fade back in.
            position = target
            error = 0
            gain = 0
            playing = true
        }
        errorFrames = error

        let correction = min(max(error / rate, -0.002), 0.002)
        let step = rate / deviceRate * (1 + correction)
        let fade = 1 / Float(Player.fadeFrames)

        for i in 0..<frames {
            let whole = position.rounded(.down)
            let n = Int64(whole)
            let block = n >= 0 ? n / Int64(framesPerBlock) : -1
            if block != lastBlock {
                if block >= 0, !has(block) { missing &+= 1 }
                lastBlock = block
            }
            // Look ahead so the sound fades out before a gap instead of clicking.
            let ready = !leaving && has(block) && has((n + Int64(Player.fadeFrames) + 2) / Int64(framesPerBlock))
            gain = ready ? min(1, gain + fade) : max(0, gain - fade)

            if gain > 0 {
                let t = Float(position - whole)
                out[i * 2] = gain * interpolate(n, 0, t)
                out[i * 2 + 1] = gain * interpolate(n, 1, t)
            } else {
                out[i * 2] = 0
                out[i * 2 + 1] = 0
            }
            position += step
        }
    }

    public func stats(roundTripMs: Float) -> SpeakerStats {
        lock.sync {
            let ahead = playing ? Double((newest + 1) * Int64(framesPerBlock)) - position : 0
            return SpeakerStats(
                roundTripMs: roundTripMs,
                errorMs: Float(errorFrames / rate * 1000),
                bufferedMs: Float(ahead / rate * 1000),
                missingBlocks: missing,
                lateBlocks: late)
        }
    }

    @inline(__always) private func has(_ block: Int64) -> Bool {
        block >= 0 && tags[Int(block % Int64(Player.blocks))] == block
    }

    @inline(__always) private func sample(_ frame: Int64, _ channel: Int) -> Float {
        guard frame >= 0 else { return 0 }
        let block = frame / Int64(framesPerBlock)
        let slot = Int(block % Int64(Player.blocks))
        guard tags[slot] == block else { return 0 }
        return audio[(slot * framesPerBlock + Int(frame % Int64(framesPerBlock))) * 2 + channel]
    }

    @inline(__always) private func interpolate(_ n: Int64, _ channel: Int, _ t: Float) -> Float {
        let a = sample(n - 1, channel), b = sample(n, channel), c = sample(n + 1, channel), d = sample(n + 2, channel)
        let c1 = 0.5 * (c - a)
        let c2 = a - 2.5 * b + 2 * c - 0.5 * d
        let c3 = 0.5 * (d - a) + 1.5 * (b - c)
        return ((c3 * t + c2) * t + c1) * t + b
    }
}
