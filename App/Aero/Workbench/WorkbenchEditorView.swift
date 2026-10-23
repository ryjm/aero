import SwiftUI
import UIKit

@MainActor
struct WorkbenchEditorView: View {
    @Bindable var model: WorkbenchModel
    var active = true
    @State private var keyboardUp = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top) { documentTitle; Spacer(minLength: 8); controls }
                        VStack(alignment: .leading, spacing: 8) { documentTitle; controls }
                    }
                    if let location = model.problem?.location {
                        Label(location, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    WorkbenchSourceEditor(model: model, active: active)
                        .frame(minHeight: max(160, geometry.size.height - 180))
                    if model.document?.editable == false, WorkbenchLimits.sourcePreview(model.draft).truncated {
                        Text("Showing first 2000 lines").font(.footnote).foregroundStyle(Color.primary.opacity(0.72))
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { if !(keyboardUp && typeSize.isAccessibilitySize) { runBar } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }

    @ViewBuilder
    private var runBar: some View {
        if let label = model.app.action.label {
            VStack(spacing: 6) {
                Button {
                    Task { await model.run() }
                } label: {
                    Text(label)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Color.shore)
                        .background(Color.tide, in: Capsule())
                }
                .buttonStyle(TactilePress())
                .disabled(!model.canRun)
                .accessibilityIdentifier("workbench-run")
                if !model.canRun { Text("Enter source first").font(.footnote).foregroundStyle(Color.primary.opacity(0.72)) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .background(.regularMaterial)
        }
    }

    private var documentTitle: some View {
        Text(model.document?.title ?? "Untitled")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel(WorkbenchSpoken.name(model.document?.title ?? "Untitled"))
            .accessibilityIdentifier("workbench-document-title")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.document?.editable == false {
                Label("Read-only", systemImage: "lock").font(.caption)
            }
            if model.edited {
                Text("Edited").font(.caption).foregroundStyle(Color.primary.opacity(0.72))
                Button("Revert") { model.revert() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("workbench-revert")
            }
        }
    }
}
