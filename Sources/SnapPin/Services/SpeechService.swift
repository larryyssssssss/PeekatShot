import Foundation
import AVFoundation
import NaturalLanguage

/// 基于 macOS 原生 AVSpeechSynthesizer 的离线单词/句子发音朗读服务
/// 自动通过 NaturalLanguage 识别所选词句语种（英文用 en-US，中文用 zh-CN，日/韩/法/德自动匹配）
@MainActor
final class SpeechService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechService()

    @Published private(set) var isSpeaking: Bool = false

    private let synthesizer = AVSpeechSynthesizer()

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: trimmed)
        let langCode = detectVoiceLanguageCode(for: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: langCode)
        // 单个单词放慢一点点听发音更清晰；长句用自然语速
        let isSingleWord = trimmed.count <= 24 && !trimmed.contains("\n") && trimmed.split(separator: " ").count <= 2
        utterance.rate = isSingleWord ? 0.44 : 0.49
        utterance.pitchMultiplier = 1.0

        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    private func detectVoiceLanguageCode(for text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .simplifiedChinese:  return "zh-CN"
        case .traditionalChinese: return "zh-TW"
        case .japanese:           return "ja-JP"
        case .korean:             return "ko-KR"
        case .french:             return "fr-FR"
        case .german:             return "de-DE"
        default:
            // 纯 ASCII 英文单词直接走美式英语清晰发音
            let asciiCount = text.unicodeScalars.filter(\.isASCII).count
            if Double(asciiCount) / Double(max(text.unicodeScalars.count, 1)) > 0.7 {
                return "en-US"
            }
            return "zh-CN"
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
}
