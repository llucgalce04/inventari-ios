import AudioToolbox
import UIKit

/// Pitido tipo lector de supermercado + vibración.
enum Feedback {
    private static let okSound: SystemSoundID = makeSound(name: "ok", frequency: 2_700, duration: 0.09)
    private static let errorSound: SystemSoundID = makeSound(name: "error", frequency: 520, duration: 0.22)

    static func success(sound: Bool, haptics: Bool) {
        if sound { AudioServicesPlaySystemSound(okSound) }
        if haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    static func warning(sound: Bool, haptics: Bool) {
        if sound { AudioServicesPlaySystemSound(errorSound) }
        if haptics { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    private static func makeSound(name: String, frequency: Double, duration: Double) -> SystemSoundID {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("beep-\(name)-v1.wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? wav(frequency: frequency, duration: duration).write(to: url, options: .atomic)
        }
        var id: SystemSoundID = 0
        AudioServicesCreateSystemSoundID(url as CFURL, &id)
        return id
    }

    /// WAV PCM 16 bits mono con una onda senoidal y rampas suaves (sin chasquidos).
    private static func wav(frequency: Double, duration: Double) -> Data {
        let rate = 44_100
        let count = Int(Double(rate) * duration)
        let fade = max(1, Int(Double(rate) * 0.008))
        var pcm = Data(capacity: count * 2)
        for i in 0..<count {
            let envelope = min(1, Double(i) / Double(fade), Double(count - 1 - i) / Double(fade))
            let sample = Int16(max(-1, min(1, sin(2 * .pi * frequency * Double(i) / Double(rate)) * 0.6 * envelope)) * 32_767)
            withUnsafeBytes(of: sample.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + pcm.count)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(16); put16(1); put16(1)
        put32(UInt32(rate)); put32(UInt32(rate * 2)); put16(2); put16(16)
        d.append(contentsOf: Array("data".utf8)); put32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}
