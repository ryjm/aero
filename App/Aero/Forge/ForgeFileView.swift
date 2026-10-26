import AeroKit
import SwiftUI
import UrgitKit

struct ForgeFileView: View {
    let file: FileState
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @ScaledMetric(relativeTo: .body) private var digitWidth = 8.5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 14)
            ForgeRule()
            content
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-file")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(file.path.name)
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("File \(file.path.name)")
                .accessibilityAddTraits(.isHeader)
            if !file.path.parent.isRoot {
                Text(file.path.parent.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .accessibilityLabel("In \(file.path.parent.segments.joined(separator: ", "))")
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch file.body {
        case .loading:
            placeholderLines
        case let .failed(problem):
            ScrollView {
                ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                    .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .loaded(display), let .refreshing(display):
            switch display {
            case let .text(lines, omitted):
                text(lines, omitted: omitted)
            case let .binary(byteCount):
                withheld("Binary file", "\(ByteSize.describe(byteCount)). Open on web to download it.", web: true)
            case let .tooLarge(byteCount):
                withheld("Too large to show", "\(ByteSize.describe(byteCount)) is more than the ship sends inline.", web: true)
            case .notLoaded:
                withheld("Contents not sent", "The ship left this file out of its reply.", web: false)
            }
        }
    }

    private static let lazyAbove = 1_000

    private func text(_ lines: [String], omitted: Int) -> some View {
        let gutter = digitWidth * CGFloat(max(2, String(lines.count).count))
        return ScrollView {
            if lines.count > Self.lazyAbove {
                LazyVStack(alignment: .leading, spacing: 0) {
                    rows(lines, omitted: omitted, gutter: gutter)
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    rows(lines, omitted: omitted, gutter: gutter)
                }
                .padding(.vertical, 12)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func rows(_ lines: [String], omitted: Int, gutter: CGFloat) -> some View {
        if lines.isEmpty {
            Text("Empty file")
                .font(.subheadline)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(String(index + 1))
                    .font(.footnote.monospaced())
                    .monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .frame(width: gutter, alignment: .trailing)
                    .accessibilityIdentifier("forge-caption-gutter-\(index + 1)")
                Text(line.isEmpty ? " " : line)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line.isEmpty ? "Blank line" : line)
            .accessibilityValue("line \(index + 1)")
            .accessibilityIdentifier("forge-line-\(index + 1)")
        }
        if omitted > 0 {
            Text("\(omitted) more lines not shown")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .accessibilityIdentifier("forge-lines-omitted")
        }
    }

    private var placeholderLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(String(index + 1))
                        .font(.footnote.monospaced())
                        .frame(width: digitWidth * 2, alignment: .trailing)
                    Text(index.isMultiple(of: 3) ? "struct Placeholder: View {" : "    let line = \"of code\"")
                        .font(.body.monospaced())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading file")
    }

    private func withheld(_ title: String, _ message: String, web: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                if web {
                    OpenOnWebButton(openWeb: openWeb)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-withheld")
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
