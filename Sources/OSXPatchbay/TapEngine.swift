import AVFoundation
import CoreAudio

/// Taps a group of processes as a stereo mix. Without `playInto` it measures the level
/// and records; with `playInto` it plays the audio into the given device.
final class TapEngine {
    static let uidPrefix = "local.osxpatchbay."

    private let description: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private(set) var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "osxpatchbay.io", qos: .userInteractive)
    private let lock = NSLock()
    private var peakLeft: Float = 0
    private var peakRight: Float = 0
    private var file: AVAudioFile?
    private var writeError: Error?

    private(set) var processes: [AudioObjectID]
    private(set) var muted: Bool

    init(name: String, uid: String, processes: [AudioObjectID], muted: Bool,
         playInto output: String? = nil, recordTo url: URL? = nil) throws {
        self.processes = processes
        self.muted = muted
        description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = name
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = muted ? .muted : .unmuted
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), L("Could not tap the audio"))
            var config: [String: Any] = [
                kAudioAggregateDeviceNameKey: name,
                kAudioAggregateDeviceUIDKey: Self.uidPrefix + uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ]
            if let output {
                // The target device is the clock; Core Audio adjusts the tap to it.
                config[kAudioAggregateDeviceMainSubDeviceKey] = output
                config[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output,
                                                                 kAudioSubDeviceInputChannelsKey: 0]]
            }
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device),
                      L("Could not create the audio device"))
            if output != nil { try startPlaying() } else { try startReading(recordTo: url) }
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    private func startPlaying() throws {
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) { _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
            // Inputs of the device would come first; the tap is always last.
            guard inputs.count > 0, outputs.count > 0 else { return }
            let from = inputs[inputs.count - 1], to = outputs[0]
            guard from.mNumberChannels == to.mNumberChannels, let source = from.mData, let target = to.mData else { return }
            memcpy(target, source, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }, L("Could not open the target device"))
        try check(AudioDeviceStart(device, ioProc), L("Could not start the target device"))
    }

    private func startReading(recordTo url: URL?) throws {
        var format = audioValue(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
        guard let avFormat = AVAudioFormat(streamDescription: &format) else {
            throw AudioError(step: L("Could not read the audio format"), status: -1)
        }
        if let url {
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.mSampleRate,
                AVNumberOfChannelsKey: format.mChannelsPerFrame,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ], commonFormat: avFormat.commonFormat, interleaved: avFormat.isInterleaved)
        }
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, ioQueue) { [weak self] _, input, _, _, _ in
            self?.consume(input, avFormat)
        }, L("Could not read the audio device"))
        try check(AudioDeviceStart(device, ioProc), L("Could not start the audio device"))
    }

    private func consume(_ input: UnsafePointer<AudioBufferList>, _ format: AVAudioFormat) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var peaks: [Float] = [0, 0]
        var channel = 0
        for buffer in buffers {
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let stride = max(1, Int(buffer.mNumberChannels))
            if let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<count {
                    let c = min(1, channel + i % stride)
                    peaks[c] = max(peaks[c], abs(data[i]))
                }
            }
            channel += stride
        }
        lock.lock()
        peakLeft = max(peakLeft, peaks[0])
        peakRight = max(peakRight, peaks[1])
        lock.unlock()
        if let file, let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input) {
            do { try file.write(from: pcm) } catch { lock.lock(); writeError = error; lock.unlock() }
        }
    }

    /// Peak level since the last call.
    func takePeaks() -> (Float, Float) {
        lock.lock(); defer { lock.unlock() }
        let result = (peakLeft, peakRight)
        peakLeft = 0; peakRight = 0
        return result
    }

    var recordingError: Error? { lock.lock(); defer { lock.unlock() }; return writeError }

    /// Changes sources or muting without recreating the device,
    /// so the audio in the target does not drop out.
    func update(processes: [AudioObjectID], muted: Bool) throws {
        guard processes != self.processes || muted != self.muted else { return }
        description.processes = processes
        description.muteBehavior = muted ? .muted : .unmuted
        try check(setTapDescription(tap, description), L("Could not change the cable"))
        self.processes = processes
        self.muted = muted
    }

    func stop() {
        if let ioProc {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
            self.ioProc = nil
        }
        ioQueue.sync { file = nil }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }

    /// Removes devices left behind after a crash.
    static func removeLeftovers() {
        for device in audioObjectList(kAudioHardwarePropertyDevices)
        where audioString(device, kAudioDevicePropertyDeviceUID)?.hasPrefix(uidPrefix) == true {
            AudioHardwareDestroyAggregateDevice(device)
        }
    }
}
