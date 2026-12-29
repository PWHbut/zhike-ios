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

    /// 归一为 4 位小写字母+数字才采信。
    /// 混淆映射先行：先把 OCR 易混字符纠正（o->0、l/i/|->1、s->5、b->8，
    /// 大写先转小写再映射），再过滤字符集判长度——顺序反了的话 o/l/i/s/b
    /// 本身是小写字母会被当合法字符直接采信，纠正分支永远走不到。
    static func normalize(_ candidates: [String]) -> String? {
        for candidate in candidates {
            let mapped = candidate.lowercased().map { char -> Character in
                switch char {
                case "o": return "0"
                case "l", "i", "|": return "1"
                case "s": return "5"
                case "b": return "8"
                default: return char
                }
            }
            let cleaned = mapped.filter {
                ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9")
            }
            if cleaned.count == 4 { return String(cleaned) }
        }
        return nil
    }
}
