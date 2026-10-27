import AeroKit
import SwiftUI
import UrgitKit

struct ForgeReadmeView: View {
    let readme: ReadmeState
    let openFile: @MainActor (FilePath) -> Void
    let retry: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch readme {
            case .none:
                EmptyView()
            case let .loading(path):
                fileRow(path)
                placeholder
            case let .loaded(display):
                fileRow(display.path)
                ForgeReadmeBlocks(blocks: display.blocks)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                if display.truncated {
                    Button("Read more") { openFile(display.path) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                        .accessibilityHint("Opens the whole file")
                        .accessibilityIdentifier("forge-readme-more")
                }
            case let .failed(path, problem):
                fileRow(path)
                failed(path, problem: problem)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-readme")
    }

    private func fileRow(_ path: FilePath) -> some View {
        Button {
            openFile(path)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(path.name)
                    .font(.footnote.monospaced())
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ForgeChevron()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Readme file \(path.name)")
        .accessibilityHint("Opens the file")
        .accessibilityIdentifier("forge-readme-file")
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repository title").font(ForgeType.title)
            Text("A paragraph of the README that describes what the repository is for and how to build it.").font(.body)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading README")
    }

    private func failed(_ path: FilePath, problem: ForgeProblem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(path.name) did not load. \(problem.message)")
                .font(.footnote)
                .foregroundStyle(ForgeInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Retry", action: retry)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("forge-readme-retry")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-readme-problem")
    }
}

struct ForgeReadmeBlocks: View {
    let blocks: [MarkdownBlocks.Block]
    @ScaledMetric(relativeTo: .body) private var bullet: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(numbered) { entry in
                block(entry.block, heading: entry.heading)
            }
        }
    }

    private var numbered: [ForgeReadmeEntry] {
        var entries: [ForgeReadmeEntry] = []
        entries.reserveCapacity(blocks.count)
        var headings = 0
        for (index, block) in blocks.enumerated() {
            if case .heading = block {
                headings += 1
                entries.append(ForgeReadmeEntry(id: index, block: block, heading: headings))
            } else {
                entries.append(ForgeReadmeEntry(id: index, block: block, heading: 0))
            }
        }
        return entries
    }

    @ViewBuilder private func block(_ block: MarkdownBlocks.Block, heading: Int) -> some View {
        switch block {
        case let .heading(level, text):
            Text(Self.inline(text))
                .font(level <= 1 ? ForgeType.title : (level == 2 ? ForgeType.heading : .headline))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, heading == 1 ? 0 : 8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("forge-readme-heading-\(heading)")
        case let .paragraph(text):
            Text(Self.inline(text))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        case let .item(text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.body)
                    .hidden()
                    .overlay {
                        Circle()
                            .fill(Color.primary)
                            .frame(width: bullet, height: bullet)
                    }
                    .accessibilityHidden(true)
                Text(Self.inline(text))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case let .code(text):
            Text(text)
                .font(.footnote.monospaced())
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ForgeInk.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var attributed = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        let linked = attributed.runs.filter { $0.link != nil }.map(\.range)
        for range in linked {
            attributed[range].link = nil
        }
        return attributed
    }
}

private struct ForgeReadmeEntry: Identifiable {
    let id: Int
    let block: MarkdownBlocks.Block
    let heading: Int
}
