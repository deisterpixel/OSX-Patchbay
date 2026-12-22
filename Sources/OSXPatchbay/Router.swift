import AVFoundation
import CoreAudio
import Foundation

/// Keeps the running audio taps in line with the plugged cables.
/// All Core Audio calls run on a queue of their own.
final class Router {
    struct Request: Equatable {
        var key: String
        var name: String
        var inputs: [TapInput]
        var output: String?
        var file: URL?
    }

    var onError: ((String?) -> Void)?
    private let queue = DispatchQueue(label: "osxpatchbay.router")
    private let lock = NSLock()
    private var engines: [String: TapEngine] = [:]
    private var last: [Request] = []

    func apply(_ requests: [Request]) {
        queue.async { [self] in
            guard requests != last else { return }
            var message: String?
            let wanted = Set(requests.map(\.key))
            for key in engines.keys where !wanted.contains(key) { replace(key, with: nil) }
            for request in requests {
                do {
                    if let engine = engine(request.key), engine.fits(request.inputs, output: request.output) {
                        try engine.update(request.inputs)
                    } else {
                        let open = replace(request.key, with: nil)
                        replace(request.key, with: try TapEngine(
                            name: request.name, uid: request.key, inputs: request.inputs,
                            playInto: request.output, recordTo: request.file,
                            continuing: open?.url == request.file ? open : nil))
                    }
                } catch {
                    replace(request.key, with: nil)
                    message = error.localizedDescription
                }
            }
            last = message == nil ? requests : []
            DispatchQueue.main.async { self.onError?(message) }
        }
    }

    private func engine(_ key: String) -> TapEngine? {
        lock.lock(); defer { lock.unlock() }
        return engines[key]
    }

    @discardableResult
    private func replace(_ key: String, with engine: TapEngine?) -> AVAudioFile? {
        lock.lock()
        let old = engines[key]
        engines[key] = engine
        lock.unlock()
        return old?.stop()
    }

    func peaks() -> [String: (Float, Float)] {
        lock.lock(); let current = engines; lock.unlock()
        return current.mapValues { $0.takePeaks() }
    }

    func recordingError(_ key: String) -> String? { engine(key)?.recordingError?.localizedDescription }

    func stopAll() {
        queue.sync {
            for key in Array(engines.keys) { replace(key, with: nil) }
            last = []
        }
    }
}
