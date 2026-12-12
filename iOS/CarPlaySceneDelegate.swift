import CarPlay
import UIKit

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var session: CarVoiceSession?
    private var interface: CPInterfaceController?
    private var list: CPListTemplate?
    private var voice: CPVoiceControlTemplate?
    private var lines: [(you: Bool, text: String)] = []
    private var live = false

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        interface = interfaceController
        let talk = CarVoiceSession(settings: DialogueSettings())
        talk.onState = { [weak self] state in
            DispatchQueue.main.async { self?.show(state) }
        }
        talk.onLine = { [weak self] you, text in
            DispatchQueue.main.async { self?.addLine(you: you, text: text) }
        }
        talk.onLive = { [weak self] live in
            DispatchQueue.main.async {
                self?.live = live
                self?.reload()
            }
        }
        session = talk
        let root = CPListTemplate(title: "Holix", sections: sections())
        list = root
        interfaceController.setRootTemplate(root, animated: true, completion: nil)
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        session?.stop()
        session = nil
        interface = nil
        list = nil
    }

    private func sections() -> [CPListSection] {
        let settings = DialogueSettings()
        let address = settings.gateway
        let start = CPListItem(text: live ? "Завершить" : "Начать разговор", detailText: address)
        start.handler = { [weak self] _, done in
            if self?.live == true {
                self?.session?.stop()
            } else {
                self?.begin()
            }
            done()
        }
        let cut = CPListItem(text: "Перебить", detailText: "Остановить ответ")
        cut.handler = { [weak self] _, done in
            self?.session?.barge()
            done()
        }
        var items: [CPListItem] = [start, cut]
        if lines.isEmpty {
            let hint = CPListItem(text: "Диалог", detailText: "Нажмите «Начать разговор» и говорите")
            hint.isEnabled = false
            items.append(hint)
        } else {
            items.append(contentsOf: lines.suffix(8).map { line in
                CPListItem(text: line.you ? "Вы" : "Holix", detailText: line.text)
            })
        }
        return [CPListSection(items: items)]
    }

    private func reload() {
        list?.updateSections(sections())
    }

    private func makeVoice() -> CPVoiceControlTemplate {
        CPVoiceControlTemplate(voiceControlStates: [
            CPVoiceControlState(identifier: "idle", titleVariants: ["Holix"], image: nil, repeats: false),
            CPVoiceControlState(identifier: "listening", titleVariants: ["Слушаю"], image: nil, repeats: true),
            CPVoiceControlState(identifier: "hearing", titleVariants: ["Слышу"], image: nil, repeats: true),
            CPVoiceControlState(identifier: "thinking", titleVariants: ["Думаю"], image: nil, repeats: true),
            CPVoiceControlState(identifier: "speaking", titleVariants: ["Говорю"], image: nil, repeats: true),
        ])
    }

    private func begin() {
        guard let interface else { return }
        let template = makeVoice()
        voice = template
        interface.pushTemplate(template, animated: true) { [weak self] success, _ in
            guard let self, success else { return }
            self.voice?.activateVoiceControlState(withIdentifier: "listening")
            self.session?.start()
        }
    }

    private func show(_ state: String) {
        let known = ["listening", "hearing", "thinking", "speaking"]
        voice?.activateVoiceControlState(withIdentifier: known.contains(state) ? state : "idle")
        if state == "idle" {
            interface?.popTemplate(animated: true) { _, _ in }
        }
    }

    private func addLine(you: Bool, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lines.append((you, String(trimmed.prefix(180))))
        if lines.count > 24 { lines.removeFirst(lines.count - 24) }
        reload()
    }
}
