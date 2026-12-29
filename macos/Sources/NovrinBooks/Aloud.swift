import AVFoundation
import BooksCore

/// Says one sentence at a time. The tests have a silent one.
@MainActor protocol Speaker: AnyObject {
    func say(_ text: String, voice: String?, language: String, speed: Double, then: @escaping @MainActor () -> Void)
    func stop()
}
/// The voices of macOS, on this Mac.
@MainActor final class MacSpeaker: NSObject, Speaker, AVSpeechSynthesizerDelegate {
    private var voice: AVSpeechSynthesizer?
    private var then: (@MainActor () -> Void)?
    private var now: ObjectIdentifier?
    func say(_ text: String, voice id: String?, language: String, speed: Double, then: @escaping @MainActor () -> Void) {
        let v = voice ?? AVSpeechSynthesizer()
        v.delegate = self
        voice = v
        let u = AVSpeechUtterance(string: text)
        u.voice = id.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? (language.isEmpty ? nil : AVSpeechSynthesisVoice(language: language))
        u.rate = Float(speed)
        self.then = then
        now = ObjectIdentifier(u)
        v.speak(u)
    }
    func stop() { then = nil; now = nil; voice?.stopSpeaking(at: .immediate) }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        DispatchQueue.main.async { MainActor.assumeIsolated { if self.now == id { let t = self.then; self.then = nil; self.now = nil; t?() } } }
    }
    /// Those for a language first; without one, all.
    static func voices(_ language: String) -> [(id: String, name: String)] {
        let own = language.prefix(2).lowercased()
        return AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) && (own.isEmpty || $0.language.lowercased().hasPrefix(own)) }
            .sorted { ($1.quality.rawValue, $0.name) < ($0.quality.rawValue, $1.name) }.map { ($0.identifier, "\($0.name) (\($0.language))") }
    }
}
