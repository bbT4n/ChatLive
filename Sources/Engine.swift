import CoreMedia
import Foundation
import ScreenCaptureKit
import Translation
import UIKit

/// 가장 최근 화면 한 장만 들고 있는 상자
final class FrameBox: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "chatlive.frames")
    private var latest: CVPixelBuffer?
    private var received = 0

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        latest = image
        received += 1
    }

    func take() -> (CVPixelBuffer?, Int) {
        queue.sync {
            defer { latest = nil }
            return (latest, received)
        }
    }
}

/// 화면 받기 → 글자 읽기 → 번역 → 번역 창 표시
@MainActor
final class Engine: NSObject, ObservableObject {
    @Published var isCapturing = false
    @Published var frameCount = 0
    @Published var lineCount = 0
    @Published var logs: [String] = []

    let pip = PiP()

    private var stream: SCStream?
    private var loop: Task<Void, Never>?
    private var language = SourceLanguage.all[0]
    private var observing = false
    private let frames = FrameBox()

    override init() {
        super.init()
        pip.onLog = { [weak self] in self?.log($0) }
    }

    nonisolated func log(_ text: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        DispatchQueue.main.async {
            self.logs.append("\(time) \(text)")
            if self.logs.count > 200 { self.logs.removeFirst(50) }
        }
    }

    func start(language: SourceLanguage) {
        self.language = language
        pip.activateAudio()
        let picker = SCContentSharingPicker.shared
        if !observing {
            picker.add(self)
            observing = true
        }
        picker.isActive = true
        picker.present()
        log("화면 선택 창 요청")
    }

    func stop() {
        let old = stream
        finish("화면 읽기 중지")
        Task { try? await old?.stopCapture() }
    }

    private func finish(_ reason: String) {
        loop?.cancel()
        loop = nil
        stream = nil
        isCapturing = false
        _ = frames.take()
        SCContentSharingPicker.shared.isActive = false
        log(reason)
    }

    private func begin(_ filter: SCContentFilter) async {
        if let old = stream {
            stream = nil
            loop?.cancel()
            try? await old.stopCapture()
        }
        let config = SCStreamConfiguration()
        let size = UIScreen.main.nativeBounds.size
        config.width = Int(size.width)
        config.height = Int(size.height)
        let made = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try made.addStreamOutput(frames, type: .screen, sampleHandlerQueue: frames.queue)
            try await made.startCapture()
            stream = made
            isCapturing = true
            log("화면 읽기 시작")
            pip.start()
            let language = self.language
            let frames = self.frames
            loop = Task.detached(priority: .userInitiated) { [weak self] in
                await self?.run(language, frames)
            }
        } catch {
            log("화면 읽기 실패: \(error.localizedDescription)")
        }
    }

    /// 새 화면이 있으면 약 1초마다 한 번씩 읽고 번역
    private nonisolated func run(_ language: SourceLanguage, _ frames: FrameBox) async {
        let source = Locale.Language(identifier: language.id)
        let target = Locale.Language(identifier: "ko")
        let status = await LanguageAvailability().status(from: source, to: target)
        if status != .installed { log("번역 언어가 아직 없음. 1번 버튼을 먼저 눌러 주세요") }
        let session = TranslationSession(installedSource: source, target: target)

        var cache: [String: String] = [:]
        var shown = ""
        var lastError = ""

        while !Task.isCancelled {
            let (frame, count) = frames.take()
            if let frame {
                do {
                    let began = Date()
                    let messages = Array(try ChatReader.read(frame, language: language.ocr).suffix(5))
                    let readTime = Date().timeIntervalSince(began)

                    var fresh: [String] = []
                    for text in messages where cache[text] == nil && !fresh.contains(text) { fresh.append(text) }
                    if !fresh.isEmpty {
                        if cache.count > 500 { cache = cache.filter { messages.contains($0.key) } }
                        let requests = fresh.enumerated().map {
                            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                        }
                        for response in try await session.translations(from: requests) {
                            cache[response.sourceText] = response.targetText
                        }
                        log(String(format: "새 메시지 %d개 (읽기 %.1f초, 전체 %.1f초)",
                                   fresh.count, readTime, Date().timeIntervalSince(began)))
                    }

                    let text = messages.compactMap { cache[$0] }.map { "• " + $0 }.joined(separator: "\n")
                    let changed = !text.isEmpty && text != shown
                    if changed { shown = text }
                    await MainActor.run {
                        frameCount = count
                        lineCount = messages.count
                        if changed { pip.show(text) }
                    }
                    lastError = ""
                } catch {
                    let message = String(describing: error)
                    if message != lastError { log("처리 오류: \(message)") }
                    lastError = message
                }
            }
            try? await Task.sleep(for: .seconds(0.8))
        }
    }
}

extension Engine: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in await self.begin(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        log("화면 선택 취소됨")
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        log("화면 선택 창 실패: \(error.localizedDescription)")
    }
}

extension Engine: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.finish("화면 읽기가 끊김: \(error.localizedDescription)")
        }
    }
}
