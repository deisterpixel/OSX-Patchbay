import AVFoundation
import CoreAudio

/// One cable end inside an engine: which processes to tap and how loud to mix them.
struct TapInput: Equatable {
    var id: String
    var processes: [AudioObjectID]
    var muted = false
    var gain: Float = 1
}

/// Taps one or more sources and mixes them in stereo. Without `playInto` it measures the level
/// and records; with `playInto` it plays the mix into the given device.
final class TapEngine {
    static let uidPrefix = "local.osxpatchbay."
    private static let maxFrames = 16384

    let output: String?
    private(set) var inputs: [TapInput]
    private var descriptions: [CATapDescription] = []
    private var taps: [AudioObjectID] = []
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "osxpatchbay.io", qos: .userInteractive)

    // Shared with the audio thread. Plain floats: a late value only delays a volume step by one buffer.
    private let wantedGains: UnsafeMutablePointer<Float>
    private let currentGains: UnsafeMutablePointer<Float>
    private let mix: UnsafeMutablePointer<Float>
    private let cycles = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    private let lock = NSLock()
    private var peakLeft: Float = 0
    private var peakRight: Float = 0
    private var file: AVAudioFile?
    private var writeError: Error?

    /// `continuing` is the open file of a previous engine, so a recording survives new cables.
    init(name: String, uid: String, inputs: [TapInput], playInto output: String? = nil,
         recordTo url: URL? = nil, continuing openFile: AVAudioFile? = nil) throws {
        self.inputs = inputs
        self.output = output
        let count = max(1, inputs.count)
        wantedGains = .allocate(capacity: count)
        currentGains = .allocate(capacity: count)
        mix = .allocate(capacity: Self.maxFrames * 2)
        wantedGains.initialize(repeating: 0, count: count)
        currentGains.initialize(repeating: 0, count: count)
        mix.initialize(repeating: 0, count: Self.maxFrames * 2)
        cycles.initialize(to: 0)
        do {
            for (index, input) in inputs.enumerated() {
                let description = CATapDescription(stereoMixdownOfProcesses: input.processes)
                description.name = name
                description.uuid = UUID()
                description.isPrivate = true
                description.muteBehavior = input.muted ? .muted : .unmuted
                var tap = AudioObjectID(kAudioObjectUnknown)
                try check(AudioHardwareCreateProcessTap(description, &tap), L("Could not tap the audio"))
                descriptions.append(description)
                taps.append(tap)
                wantedGains[index] = input.gain
                currentGains[index] = input.gain
            }
            var config: [String: Any] = [
                kAudioAggregateDeviceNameKey: name,
                kAudioAggregateDeviceUIDKey: Self.uidPrefix + uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: descriptions.map {
                    [kAudioSubTapUIDKey: $0.uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]
                }
            ]
            if let output {
                // The target device is the clock; Core Audio adjusts the taps to it.
                config[kAudioAggregateDeviceMainSubDeviceKey] = output
                config[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output,
                                                                 kAudioSubDeviceInputChannelsKey: 0]]
            }
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device),
                      L("Could not create the audio device"))
            if let output { try startPlaying(into: output) } else { try startReading(recordTo: url, continuing: openFile) }
        } catch {
            stop()
            throw error
        }
    }

    deinit {
        stop()
        wantedGains.deallocate(); currentGains.deallocate(); mix.deallocate(); cycles.deallocate()
    }

    // MARK: Audio

    /// Mixes all taps into `mix` and returns the number of frames. Volume changes are ramped to avoid clicks.
    private static func mixdown(_ input: UnsafePointer<AudioBufferList>, count: Int, into mix: UnsafeMutablePointer<Float>,
                                wanted: UnsafeMutablePointer<Float>, current: UnsafeMutablePointer<Float>) -> Int {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // Inputs of the device would come first; the taps are always last.
        let first = buffers.count - count
        guard first >= 0, count > 0 else { return 0 }
        var frames = 0
        for i in 0..<count {
            let buffer = buffers[first + i]
            let channels = Int(buffer.mNumberChannels)
            if channels > 0 { frames = max(frames, min(maxFrames, Int(buffer.mDataByteSize) / 4 / channels)) }
        }
        memset(mix, 0, frames * 2 * MemoryLayout<Float>.size)
        for i in 0..<count {
            let buffer = buffers[first + i]
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let length = min(frames, Int(buffer.mDataByteSize) / 4 / channels)
            guard length > 0 else { continue }
            let right = channels > 1 ? 1 : 0
            var gain = current[i]
            let goal = wanted[i], step = (goal - gain) / Float(length)
            for f in 0..<length {
                gain += step
                mix[f * 2] += data[f * channels] * gain
                mix[f * 2 + 1] += data[f * channels + right] * gain
            }
            current[i] = goal
        }
        return frames
    }

    private func startPlaying(into output: String) throws {
        let (left, right) = stereoChannels(ofDevice: output)
        let count = inputs.count, mix = mix, wanted = wantedGains, current = currentGains, cycles = cycles
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) { _, input, _, output, _ in
            let frames = Self.mixdown(input, count: count, into: mix, wanted: wanted, current: current)
            var base = 0
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                let channels = Int(buffer.mNumberChannels)
                if let data = buffer.mData?.assumingMemoryBound(to: Float.self), channels > 0 {
                    memset(data, 0, Int(buffer.mDataByteSize))
                    let length = min(frames, Int(buffer.mDataByteSize) / 4 / channels)
                    if left >= base && left < base + channels {
                        for f in 0..<length { data[f * channels + left - base] = mix[f * 2] }
                    }
                    if right >= base && right < base + channels {
                        for f in 0..<length { data[f * channels + right - base] = mix[f * 2 + 1] }
                    }
                }
                base += channels
            }
            cycles.pointee += 1
        }, L("Could not open the target device"))
        try check(AudioDeviceStart(device, ioProc), L("Could not start the target device"))
    }

    private func startReading(recordTo url: URL?, continuing openFile: AVAudioFile?) throws {
        var rate: Float64 = audioValue(device, kAudioDevicePropertyNominalSampleRate, 0)
        if rate <= 0, let tap = taps.first {
            rate = audioValue(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()).mSampleRate
        }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.maxFrames)) else {
            throw AudioError(step: L("Could not read the audio format"), status: -1)
        }
        if let url {
            if let openFile, openFile.processingFormat == format {
                file = openFile
            } else if FileManager.default.fileExists(atPath: url.path) {
                // Never overwrite what has been recorded so far.
                throw AudioError(step: L("The audio format changed. The recording so far is saved."), status: -1)
            } else {
                file = try AVAudioFile(forWriting: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ], commonFormat: .pcmFormatFloat32, interleaved: true)
            }
        }
        let count = inputs.count
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, ioQueue) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            let frames = Self.mixdown(input, count: count, into: mix, wanted: wantedGains, current: currentGains)
            consume(frames, pcm)
        }, L("Could not read the audio device"))
        try check(AudioDeviceStart(device, ioProc), L("Could not start the audio device"))
    }

    private func consume(_ frames: Int, _ pcm: AVAudioPCMBuffer) {
        cycles.pointee += 1
        guard frames > 0 else { return }
        var left: Float = 0, right: Float = 0
        for f in 0..<frames {
            left = max(left, abs(mix[f * 2]))
            right = max(right, abs(mix[f * 2 + 1]))
        }
        lock.lock()
        peakLeft = max(peakLeft, left)
        peakRight = max(peakRight, right)
        lock.unlock()
        if let file, let data = pcm.floatChannelData {
            memcpy(data[0], mix, frames * 2 * MemoryLayout<Float>.size)
            pcm.frameLength = AVAudioFrameCount(frames)
            do { try file.write(from: pcm) } catch { lock.lock(); writeError = error; lock.unlock() }
        }
    }

    // MARK: State

    /// Peak level since the last call.
    func takePeaks() -> (Float, Float) {
        lock.lock(); defer { lock.unlock() }
        let result = (peakLeft, peakRight)
        peakLeft = 0; peakRight = 0
        return result
    }

    var recordingError: Error? { lock.lock(); defer { lock.unlock() }; return writeError }
    var isRunning: Bool { cycles.pointee > 0 }

    /// Whether `update` is enough, or the engine has to be rebuilt for other cables or another device.
    func fits(_ inputs: [TapInput], output: String?) -> Bool {
        output == self.output && inputs.map(\.id) == self.inputs.map(\.id)
    }

    /// Changes volume, processes or muting without interrupting the audio.
    func update(_ next: [TapInput]) throws {
        for (index, input) in next.enumerated() where input != inputs[index] {
            wantedGains[index] = input.gain
            if input.processes != inputs[index].processes || input.muted != inputs[index].muted {
                descriptions[index].processes = input.processes
                descriptions[index].muteBehavior = input.muted ? .muted : .unmuted
                try check(setTapDescription(taps[index], descriptions[index]), L("Could not change the cable"))
            }
            inputs[index] = input
        }
    }

    /// Ends all taps. Returns the open recording, so another engine can continue it.
    @discardableResult
    func stop() -> AVAudioFile? {
        if let ioProc {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
            self.ioProc = nil
        }
        let open = ioQueue.sync { () -> AVAudioFile? in defer { file = nil }; return file }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        for tap in taps { AudioHardwareDestroyProcessTap(tap) }
        taps = []
        return open
    }

    /// Removes devices left behind after a crash.
    static func removeLeftovers() {
        for device in audioObjectList(kAudioHardwarePropertyDevices)
        where audioString(device, kAudioDevicePropertyDeviceUID)?.hasPrefix(uidPrefix) == true {
            AudioHardwareDestroyAggregateDevice(device)
        }
    }
}
