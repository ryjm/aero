import SwiftUI
import UIKit

@MainActor
struct WorkbenchSourceEditor: UIViewRepresentable {
    @Bindable var model: WorkbenchModel
    let active: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.keyboardDismissMode = .interactive
        view.backgroundColor = .clear
        view.textColor = .label
        view.accessibilityIdentifier = "workbench-editor"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let accessory = UIToolbar()
        accessory.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() }),
        ]
        accessory.sizeToFit()
        view.inputAccessoryView = accessory
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.clearHighlight(in: view)
        let readOnly = model.document?.editable == false
        let text = readOnly ? WorkbenchLimits.sourcePreview(model.draft).text : model.draft
        if view.text != text { view.text = text }
        view.isEditable = !readOnly
        view.accessibilityLabel = model.app.editorLanguage + " source"
        if (!active || model.ring.pane != .editor), view.isFirstResponder {
            Task { @MainActor [weak view] in view?.resignFirstResponder() }
        }
        context.coordinator.updateFocus(in: view, active: active)
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        coordinator.focusTask?.cancel()
        view.delegate = nil
    }

    @discardableResult
    static func select(line: Int, in view: UITextView) -> Bool {
        guard line > 0 else { return false }
        let text = (view.text ?? "") as NSString
        var start = 0
        for _ in 1..<line {
            guard start < text.length else { return false }
            start = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
        }
        guard start <= text.length else { return false }
        if line > 1, start == text.length, !text.hasSuffix("\n"), !text.hasSuffix("\r") { return false }
        let range = text.lineRange(for: NSRange(location: start, length: 0))
        if view.isEditable {
            view.becomeFirstResponder()
        } else {
            view.textStorage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: range)
        }
        view.selectedRange = range
        view.scrollRangeToVisible(range)
        return true
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let model: WorkbenchModel
        var focusTask: Task<Void, Never>?
        private var requestedLine: Int?
        private var highlighted = false

        init(model: WorkbenchModel) { self.model = model }

        func textViewDidChange(_ textView: UITextView) {
            model.draft = textView.text ?? ""
        }

        func select(line: Int, in view: UITextView) {
            let selected = WorkbenchSourceEditor.select(line: line, in: view)
            highlighted = selected && !view.isEditable
            if !highlighted { model.focusLine = nil }
        }

        func clearHighlight(in view: UITextView) {
            guard highlighted else { return }
            highlighted = false
            view.textStorage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: view.textStorage.length))
            let line = requestedLine
            Task { @MainActor [weak self] in
                guard let self, model.focusLine == line else { return }
                model.focusLine = nil
            }
        }

        func updateFocus(in view: UITextView, active: Bool) {
            guard active else {
                focusTask?.cancel()
                requestedLine = nil
                return
            }
            guard requestedLine != model.focusLine else { return }
            focusTask?.cancel()
            requestedLine = model.focusLine
            guard let line = requestedLine else { return }
            focusTask = Task { @MainActor [weak view, weak self] in
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard let self, let view, model.ring.pane == .editor, model.focusLine == line else { return }
                select(line: line, in: view)
                UIAccessibility.post(notification: .layoutChanged, argument: view)
            }
        }
    }
}
