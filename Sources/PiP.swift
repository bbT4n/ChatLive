import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// 다른 앱 위에 떠 있는 번역 창 (PIP)
@MainActor
final class PiP: NSObject, AVPictureInPictureControllerDelegate {
    var onLog: ((String) -> Void)?

    private let content = AVPictureInPictureVideoCallViewController()
    private let label = UILabel()
    private var controller: AVPictureInPictureController?
    private weak var preview: UILabel?

    override init() {
        super.init()
        content.preferredContentSize = CGSize(width: 360, height: 200)
        content.view.backgroundColor = .black
        Self.style(label)
        Self.pin(label, in: content.view)
    }

    private static func style(_ label: UILabel) {
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .systemFont(ofSize: 17, weight: .medium)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.text = "번역이 여기에 표시됩니다"
    }

    private static func pin(_ label: UILabel, in view: UIView) {
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            label.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
        ])
    }

    /// 앱 안에 보이는 미리보기 칸을 만들고 PIP와 연결
    func makeSourceView() -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        let text = UILabel()
        Self.style(text)
        Self.pin(text, in: view)
        preview = text

        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onLog?("이 기기는 PIP를 지원하지 않음")
            return view
        }
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: view, contentViewController: content)
        let made = AVPictureInPictureController(contentSource: source)
        made.canStartPictureInPictureAutomaticallyFromInline = true
        made.delegate = self
        controller = made
        return view
    }

    func activateAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            onLog?("오디오 설정 실패: \(error.localizedDescription)")
        }
    }

    func start(retries: Int = 10) {
        guard let controller, !controller.isPictureInPictureActive else { return }
        activateAudio()
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        } else if retries > 0 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.4))
                self?.start(retries: retries - 1)
            }
        } else {
            onLog?("PIP를 시작할 수 없는 상태")
        }
    }

    func show(_ text: String) {
        label.text = text
        preview?.text = text
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        onLog?("번역 창 켜짐")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onLog?("번역 창 꺼짐")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        onLog?("번역 창 실패: \(error.localizedDescription)")
    }
}

struct PiPSourceView: UIViewRepresentable {
    let pip: PiP
    func makeUIView(context: Context) -> UIView { pip.makeSourceView() }
    func updateUIView(_ view: UIView, context: Context) {}
}
