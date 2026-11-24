import AeroKit
import SwiftUI

struct SeerLearning: Equatable, Sendable {
    struct Artifact: Equatable, Sendable, Identifiable {
        let id: String
        let kind: String
        let decision: String
        let unavailable: String?
        let bodyOmitted: Bool
        let objective: String?
        let text: String?
        let citations: [SeerCitation]?

        init(_ row: SeerCursor) throws(SeerDecodeError) {
            id = try row.field("artifact_ref").string()
            kind = try row.field("kind").string()
            decision = try row.field("decision").string()
            let eligible = try row.field("eligible").bool()
            unavailable = try row.optional("unavailable_reason")?.string()
            bodyOmitted = try row.field("body_omitted").bool()
            let body = eligible && unavailable == nil && !bodyOmitted ? try row.optional("body") : nil
            objective = try body?.optional("objective")?.string()
            text = try body?.optional("text")?.string()
            if let body { citations = try SeerCitation.read(body) } else { citations = nil }
        }
    }

    let artifacts: [Artifact]
    let omitted: Int
    let blocked: String?

    init(_ value: JSONValue) throws(SeerDecodeError) {
        let root = SeerCursor(value)
        let rows = try root.field("artifacts").array()
        guard rows.count <= 16 else { throw root.error("artifact limit exceeded") }
        blocked = try root.optional("blocked_reason")?.string()
        artifacts = blocked == nil ? try rows.map(Artifact.init) : []
        guard Set(artifacts.map(\.id)).count == artifacts.count else { throw root.error("duplicate artifact") }
        omitted = try root.field("omitted").count()
    }
}

struct SeerPacket: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let source: String
        let label: String?
        let inclusion: String?
        let bytes: Int
        let reason: String?

        init(_ row: SeerCursor) throws(SeerDecodeError) {
            source = try row.field("source_id").string()
            label = try row.optional("label")?.string()
            inclusion = try row.optional("inclusion")?.string()
            bytes = try row.field("included_bytes").count()
            reason = try row.optional("reason")?.string()
        }

        var state: String {
            if reason == "purged" { return "Saved text deleted" }
            if inclusion != nil {
                if reason == "listing-only" { return "File names only · \(bytes) bytes" }
                return "\(reason == nil ? "Included" : "Excerpt only") · \(bytes) bytes"
            }
            return reason.map { "Not included · \($0.replacingOccurrences(of: "-", with: " "))" } ?? "Not included"
        }
    }

    let complete: Bool
    let blocked: String?
    let entries: [Entry]?

    init(_ json: JSONValue, reference: String) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        guard try root.field("packet_ref").string() == reference else { throw root.error("packet reference mismatch") }
        complete = try root.field("complete").bool()
        blocked = try root.optional("blocked_reason")?.string()
        if let rows = try root.optional("entries")?.array() {
            guard rows.count <= 64 else { throw root.error("packet entry limit exceeded") }
            entries = try rows.map(Entry.init)
        } else {
            guard blocked != nil && !complete else { throw root.error("missing packet entries") }
            entries = nil
        }
    }
}

/// Learning is an explicit lookup, not part of the current request transcript.
struct SeerLearningSection: View {
    let client: SeerClient
    let card: CardKey
    @State private var expanded = false

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                if expanded {
                    ForEach(SeerProvider.allCases) { provider in
                        SeerProviderHistory(client: client, card: card, provider: provider)
                    }
                    .id(card)
                }
            } label: {
                Text("Previous answers and decisions").foregroundStyle(Color(uiColor: .label))
                    .accessibilityIdentifier("seer-learning-disclosure")
            }
        }
    }
}

private struct SeerProviderHistory: View {
    let client: SeerClient
    let card: CardKey
    let provider: SeerProvider
    @State private var state: SeerLoad<SeerLearning> = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(provider.title).font(.headline).accessibilityAddTraits(.isHeader)
            switch state {
            case .loading: ProgressView("Reading previous answers…")
            case .failed: Text("Previous answers could not be read. Close and reopen to try again.")
            case let .loaded(page):
                if let blocked = page.blocked {
                    Text("Previous answers unavailable: \(blocked.replacingOccurrences(of: "-", with: " ")).")
                } else if page.artifacts.isEmpty && page.omitted == 0 {
                    Text("No previous answers or decisions.")
                }
                ForEach(page.artifacts) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(row.kind) · \(row.decision)").font(.subheadline.weight(.semibold))
                        if let objective = row.objective, !objective.isEmpty { Text(verbatim: objective) }
                        if let text = row.text, !text.isEmpty {
                            Text(verbatim: text).textSelection(.enabled)
                        } else if row.bodyOmitted {
                            Text("Response omitted from this read.")
                        } else {
                            Text("Earlier response unavailable for this assistant or its sources.")
                            if let reason = row.unavailable { Text(verbatim: reason.replacingOccurrences(of: "-", with: " ")) }
                        }
                        if let citations = row.citations, !citations.isEmpty { SeerQuotations(citations: citations) }
                    }
                    .accessibilityElement(children: .contain)
                }
                if page.omitted > 0 { Text("Not shown: \(page.omitted)") }
                if !page.artifacts.isEmpty { Text("Earlier AI responses are not primary evidence. Review their sources before using them again.").font(.footnote) }
            }
        }
        .foregroundStyle(Color(uiColor: .label))
        .fixedSize(horizontal: false, vertical: true)
        .task {
            do {
                let page = try await client.learning(for: card, provider: provider)
                guard !Task.isCancelled else { return }
                state = .loaded(page)
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed("unavailable")
            }
        }
    }
}

/// Also accepts citations from other detail projections; nil is not an empty citation list.
struct SeerPacketSection: View {
    let client: SeerClient
    let reference: String?
    let citations: [SeerCitation]?
    let openWeb: (() -> Void)?
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    if let reference {
                        SeerPacketEntries(client: client, reference: reference).id(reference)
                    } else {
                        Text("No packet reference is available for this request.")
                    }
                    if let citations {
                        if citations.isEmpty { Text("No source quotations were returned.") }
                        else { SeerQuotations(citations: citations) }
                    } else {
                        Text("Source quotations are unavailable in this read.")
                    }
                    if let openWeb { Button("View request sources on the web", action: openWeb) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } label: {
            Text("Prepared sources")
                .accessibilityIdentifier("seer-packet-disclosure")
        }
        .foregroundStyle(Color(uiColor: .label))
    }
}

private struct SeerPacketEntries: View {
    let client: SeerClient
    let reference: String
    @State private var state: SeerLoad<SeerPacket> = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .loading: ProgressView("Reading prepared sources…")
            case .failed: Text("The saved sources for this request are unavailable.")
            case let .loaded(packet):
                if let reason = packet.blocked { Text("Prepared sources unavailable: \(reason.replacingOccurrences(of: "-", with: " ")).") }
                else if !packet.complete { Text("Some source material was left out.") }
                if let entries = packet.entries {
                    if entries.isEmpty { Text("No additional sources were selected.") }
                    ForEach(entries.indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            Text(verbatim: entries[index].label ?? entries[index].source)
                            Text(verbatim: entries[index].state).font(.footnote)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(entries[index].label ?? entries[index].source)
                        .accessibilityValue(entries[index].state)
                        .accessibilityIdentifier("seer-packet-entry-\(entries[index].source)")
                    }
                } else { Text("Source details were not returned.") }
            }
        }
        .task {
            do {
                let packet = try await client.packet(reference)
                guard !Task.isCancelled else { return }
                state = .loaded(packet)
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed("unavailable")
            }
        }
    }
}

private struct SeerQuotations: View {
    let citations: [SeerCitation]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Source quotations").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(citations.indices, id: \.self) { index in
                let citation = citations[index]
                Text(verbatim: citation.quote).textSelection(.enabled)
                Text("\(citation.snapshot) · bytes \(citation.start)–\(citation.end)").font(.footnote)
            }
            Text("Check that each quotation supports the answer.").font(.footnote)
        }
    }
}
