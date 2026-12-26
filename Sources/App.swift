import SwiftUI
import Translation

@main
struct ChatLiveApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct SourceLanguage: Identifiable, Hashable {
    let id: String      // 번역용 코드
    let ocr: String     // 글자 인식용 코드
    let name: String

    static let all: [SourceLanguage] = [
        .init(id: "en", ocr: "en-US", name: "영어"),
        .init(id: "ja", ocr: "ja-JP", name: "일본어"),
        .init(id: "zh-Hans", ocr: "zh-Hans", name: "중국어(간체)"),
        .init(id: "de", ocr: "de-DE", name: "독일어"),
        .init(id: "es", ocr: "es-ES", name: "스페인어"),
        .init(id: "fr", ocr: "fr-FR", name: "프랑스어"),
        .init(id: "ru", ocr: "ru-RU", name: "러시아어"),
    ]
}

struct ContentView: View {
    @StateObject private var engine = Engine()
    @AppStorage("source") private var source = "en"
    @State private var download: TranslationSession.Configuration?
    @State private var copied = false

    private var language: SourceLanguage {
        SourceLanguage.all.first { $0.id == source } ?? SourceLanguage.all[0]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PiPSourceView(pip: engine.pip)
                        .frame(height: 150)
                        .listRowInsets(EdgeInsets())
                }
                Section("준비") {
                    Picker("상대 언어", selection: $source) {
                        ForEach(SourceLanguage.all) { Text($0.name).tag($0.id) }
                    }
                    .disabled(engine.isCapturing)
                    Button("1. 번역 언어 받기") {
                        engine.log("언어 확인 시작: \(language.id) → ko")
                        let from = Locale.Language(identifier: language.id)
                        if download?.source != from {
                            download = .init(source: from, target: Locale.Language(identifier: "ko"))
                        } else {
                            download?.invalidate()
                        }
                    }
                }
                Section("실행") {
                    if engine.isCapturing {
                        Button("화면 읽기 중지", role: .destructive) { engine.stop() }
                    } else {
                        Button("2. 화면 읽기 시작") { engine.start(language: language) }
                            .fontWeight(.semibold)
                    }
                    Button("3. 번역 창 띄우기") { engine.pip.start() }
                }
                Section("상태") {
                    LabeledContent("화면 읽기", value: engine.isCapturing ? "켜짐" : "꺼짐")
                    LabeledContent("받은 화면", value: "\(engine.frameCount)장")
                    LabeledContent("읽은 메시지", value: "\(engine.lineCount)개")
                }
                Section("기록") {
                    Button(copied ? "복사했어요" : "기록 복사") {
                        UIPasteboard.general.string = engine.logs.joined(separator: "\n")
                        copied = true
                    }
                    ForEach(Array(engine.logs.suffix(30).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospaced())
                    }
                }
            }
            .navigationTitle("채팅 번역")
        }
        .onChange(of: engine.logs.count) { copied = false }
        .translationTask(download) { session in
            do {
                try await session.prepareTranslation()
                engine.log("번역 언어 준비 완료")
            } catch {
                engine.log("번역 언어 준비 실패: \(error.localizedDescription)")
            }
        }
    }
}
