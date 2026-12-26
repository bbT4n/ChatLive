import CoreML
import CoreVideo
import Foundation
import Vision

/// 화면 한 장에서 채팅 메시지를 위에서 아래 순서로 읽음
enum ChatReader {
    static func read(_ buffer: CVPixelBuffer, language: String) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // 한국어도 함께 인식해야 내 말과 번역 창을 구분해 건너뛸 수 있음
        request.recognitionLanguages = [language, "ko-KR"]
        avoidGPU(request)
        try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])

        let lines: [(text: String, box: CGRect)] = (request.results ?? []).compactMap { item in
            guard let best = item.topCandidates(1).first, best.confidence > 0.3 else { return nil }
            return (best.string.trimmingCharacters(in: .whitespacesAndNewlines), item.boundingBox)
        }
        return group(lines)
    }

    /// 앱이 뒤에 있을 때는 GPU를 쓸 수 없어 다른 장치를 고름
    private static func avoidGPU(_ request: VNRecognizeTextRequest) {
        guard let stages = try? request.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            let neural = devices.first { if case .neuralEngine = $0 { return true } else { return false } }
            let cpu = devices.first { if case .cpu = $0 { return true } else { return false } }
            if let device = neural ?? cpu { request.setComputeDevice(device, for: stage) }
        }
    }

    static func group(_ lines: [(text: String, box: CGRect)]) -> [String] {
        // 좌표는 왼쪽 아래가 0. 위쪽 제목 줄과 아래쪽 입력 칸은 제외
        let body = lines
            .filter { $0.box.midY < 0.89 && $0.box.midY > 0.08 && isForeign($0.text) }
            .sorted { $0.box.midY > $1.box.midY }

        var groups: [(text: String, last: CGRect)] = []
        for line in body {
            if let index = groups.lastIndex(where: { group in
                let gap = group.last.minY - line.box.maxY
                return gap < line.box.height * 0.6 && gap > -line.box.height * 0.5
                    && abs(group.last.minX - line.box.minX) < 0.03
            }) {
                groups[index].text += " " + line.text
                groups[index].last = line.box
            } else {
                groups.append((line.text, line.box))
            }
        }
        return groups.map(\.text)
    }

    /// 한글이 섞인 줄, 시각, 숫자, 한 글자짜리(키보드)는 건너뜀
    static func isForeign(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        if scalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return false
        }
        let letters = scalars.filter { CharacterSet.letters.contains($0) }.count
        if letters < 2 { return false }
        return text.range(of: #"^(AM|PM)?\s*\d{1,2}:\d{2}\s*(AM|PM)?$"#,
                          options: [.regularExpression, .caseInsensitive]) == nil
    }
}
