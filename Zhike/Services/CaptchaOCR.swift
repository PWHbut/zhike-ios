import Foundation
import Vision
import UIKit

/// 教务验证码识别：4 位小写字母+数字，用系统 Vision OCR（原生、无第三方库）。
/// 返回识别结果与置信度；置信度过低视为不可靠，由调用方自动换图重试，
/// 多次失败再让用户手输，不猜。
enum CaptchaOCR {
    struct Result: Equatable {
        let code: String
        let confidence: Float
        /// 置信度门槛：低于此值不预填/不自动登录，换一张验证码重试。
        var isReliable: Bool { confidence >= 0.45 }
    }

    static func recognize(imageData: Data) async -> String? {
        let result = await recognizeDetailed(imageData: imageData)
        return result?.isReliable == true ? result?.code : nil
    }

    static func recognizeDetailed(imageData: Data) async -> Result? {
        guard let image = UIImage(data: imageData), let cgImage = image.cgImage else { return nil }
        return await withCheckedContinuation { continuation in
            var resumed = false
            let resumeOnce: (Result?) -> Void = { value in
                if !resumed { resumed = true; continuation.resume(returning: value) }
            }
            let request = VNRecognizeTextRequest { request, _ in
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                // 每个候选带置信度，取能归一成 4 位且置信度最高者。
                var best: Result?
                for observation in observations {
                    for candidate in observation.topCandidates(3) {
                        guard let code = Self.normalize([candidate.string]) else { continue }
                        let result = Result(code: code, confidence: candidate.confidence)
                        if best == nil || result.confidence > (best?.confidence ?? 0) {
                            best = result
                        }
                    }
                }
                resumeOnce(best)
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
            let raw = candidate.lowercased().filter { $0.isLowercase || $0.isNumber }
            if raw.count == 4 { return raw }
            if cleaned.count == 4 { return String(cleaned) }
        }
        return nil
    }
}
