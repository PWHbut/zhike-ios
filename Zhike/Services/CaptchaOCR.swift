import Foundation
import Vision
import UIKit

/// 教务验证码识别：4 位小写字母+数字，用系统 Vision OCR（原生、无第三方库）。
/// 识别不出返回 nil，由调用方换图重试或让用户手输，不猜。
enum CaptchaOCR {
    static func recognize(imageData: Data) async -> String? {
        guard let image = UIImage(data: imageData), let cgImage = image.cgImage else { return nil }
        return await withCheckedContinuation { continuation in
            var resumed = false
            let resumeOnce: (String?) -> Void = { value in
                if !resumed { resumed = true; continuation.resume(returning: value) }
            }
            let request = VNRecognizeTextRequest { request, _ in
                let candidates = (request.results as? [VNRecognizedTextObservation] ?? [])
                    .flatMap { $0.topCandidates(3).map(\.string) }
                resumeOnce(Self.normalize(candidates))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            request.customWords = []
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                resumeOnce(nil)
            }
        }
    }

    /// 只保留小写字母与数字，恰好 4 位才采信；常见混淆字符按验证码字符集纠正。
    static func normalize(_ candidates: [String]) -> String? {
        for candidate in candidates {
            let cleaned = candidate.lowercased().unicodeScalars.compactMap { scalar -> Character? in
                let char = Character(scalar)
                if char.isLowercase || char.isNumber { return char }
                switch char {
                case "o": return "0"
                case "l", "i", "|": return "1"
                case "s": return "5"
                case "b": return "8"
                default: return nil
                }
            }
            // 纠正映射只在原文含大写/符号时才有意义；纯小写串原样采信。
            let raw = candidate.lowercased().filter { $0.isLowercase || $0.isNumber }
            if raw.count == 4 { return raw }
            if cleaned.count == 4 { return String(cleaned) }
        }
        return nil
    }
}
