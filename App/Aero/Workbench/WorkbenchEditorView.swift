import SwiftUI

@MainActor
struct WorkbenchEditorView: View {
    @Bindable var model: WorkbenchModel
    var active = true
    @Environment(\.workbenchTyping) private var typing

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !typing {
                        ViewThatFits(in: .horizontal) {
                            HStack { documentTitle; Spacer(minLength: 8); controls }.frame(minHeight: 44)
                            VStack(alignment: .leading, spacing: 8) { documentTitle; controls }
                        }
                        if let location = model.problem?.location {
                            Label(location, systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    WorkbenchSourceEditor(model: model, active: active)
                        .frame(minHeight: typing ? max(0, geometry.size.height - 40) : max(160, geometry.size.height - 180))
                    if model.document?.editable == false, WorkbenchLimits.sourcePreview(model.draft).truncated {
                        Text("Showing first 2000 lines").font(.footnote).foregroundStyle(Color.primary.opacity(0.72))
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { if !typing { runBar } }
        }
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
            .background(Color.shore)
        }
    }

    private var documentTitle: some View {
        Text(model.document?.title ?? "Untitled")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(WorkbenchSpoken.name(model.document?.title ?? "Untitled"))
            .accessibilityIdentifier("workbench-document-title")
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if model.document?.editable == false {
                Label("Read-only", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(Color.primary.opacity(0.72))
            }
            if model.edited {
                Text("Edited").font(.footnote).foregroundStyle(Color.primary.opacity(0.72))
                Button("Revert") { model.revert() }
                    .font(.footnote.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("workbench-revert")
            }
        }
    }
}
