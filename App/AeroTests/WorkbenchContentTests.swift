import Foundation
import Testing
import UIKit
@testable import Aero

struct WorkbenchContentTests {
    @Test func tableRowsAreCappedWithoutChangingSource() {
        let rows = (0..<701).map { [ObeliskCell(name: "n", aura: "@ud", value: String($0))] }
        let displayed = WorkbenchLimits.displayedRows(rows)
        #expect(displayed.count == 500)
        #expect(displayed.last?.first?.value == "499")
        #expect(rows.count == 701)
        #expect(WorkbenchLimits.displayedRows(Array(rows.prefix(2))).count == 2)
    }

    @Test func readOnlySourceCapsAt2000Lines() {
        let text = (1...2001).map { "line \($0)" }.joined(separator: "\n")
        let preview = WorkbenchLimits.sourcePreview(text)
        #expect(preview.truncated)
        #expect(preview.text.split(separator: "\n").count == 2000)
        #expect(preview.text.hasSuffix("line 2000"))
        #expect(!WorkbenchLimits.sourcePreview("one\ntwo\n").truncated)
        #expect(WorkbenchLimits.sourcePreview("one\ntwo\n").text == "one\ntwo\n")
    }

    @MainActor @Test func lineSelectionUsesUTF16Offsets() {
        let editor = UITextView()
        editor.text = "🙂 first\nsecond\nthird"
        #expect(WorkbenchSourceEditor.select(line: 2, in: editor))
        #expect((editor.text as NSString).substring(with: editor.selectedRange) == "second\n")
        #expect(!WorkbenchSourceEditor.select(line: 0, in: editor))
        #expect(!WorkbenchSourceEditor.select(line: 4, in: editor))
        #expect(!WorkbenchSourceEditor.select(line: 10, in: editor))
    }
    @MainActor @Test func editableLineSelectionBecomesFirstResponder() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        let editor = UITextView(frame: window.bounds)
        controller.view.addSubview(editor)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        editor.text = "first\nsecond"
        #expect(WorkbenchSourceEditor.select(line: 2, in: editor))
        #expect(editor.isFirstResponder)
        #expect((editor.text as NSString).substring(with: editor.selectedRange) == "second")
    }

    @MainActor @Test func readOnlyLineHighlightClearsOnUpdateAndPreservesText() {
        let model = WorkbenchModel(adapter: ControlledWorkbench())
        let coordinator = WorkbenchSourceEditor.Coordinator(model: model)
        let editor = UITextView()
        editor.isEditable = false
        editor.text = "🙂 first\nsecond\nthird"
        let text = editor.text
        coordinator.select(line: 2, in: editor)
        let range = editor.selectedRange
        #expect(!editor.isFirstResponder)
        #expect(editor.attributedText.attribute(.backgroundColor, at: range.location, effectiveRange: nil) != nil)
        #expect(editor.attributedText.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
        coordinator.clearHighlight(in: editor)
        #expect(editor.attributedText.attribute(.backgroundColor, at: range.location, effectiveRange: nil) == nil)
        #expect(editor.text == text)
    }

}
