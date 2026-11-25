import Foundation

/// Source-derived test document, not a live capture. Seer 47720e2 uses
/// manx-response:gen from its pinned base (5a187fed). Keep the shell outside
/// the article: the page also contains scripts, other data-key items and forms.
/// A ship that checks answers (desk aa14b17) also gives each grade form the
/// head's `head-revision`, posts it to the route that checks it, and keys the
/// revealed back by that revision (index.hoon:4781, 5245–5262 there).
enum SeerReviewDocument {
    struct Card {
        let owner: String
        let stack: String
        let item: String
        let title: String
        let origin: String
        let front: String
        let back: String
        let box: String
    }

    private final class ResourceBundle {}
    private static let documentHead: String = {
        guard let url = Bundle(for: ResourceBundle.self).url(forResource: "seer-review-head", withExtension: "html"),
              let head = try? String(contentsOf: url, encoding: .utf8) else { preconditionFailure("Missing review head fixture") }
        return head
    }()

    static func render(remaining: Int, card: Card?, our: String, epoch: String, stacks: Int, followed: Int, headRevision: String? = nil) -> String {
        var html = documentHead
        html.reserveCapacity(html.utf8.count + 8192)
        html += ##"<body hx-boost="true" hx-target="#seer-app" hx-select="#seer-app" hx-swap="outerHTML show:top"><main id="seer-app" class="app-shell" hx-indicator="#request-status"><aside class="sidebar"><a class="brand" href="/apps/seer/review"><span>Seer</span><span class="brand-sub">spaced repetition</span></a><nav class="primary-nav" aria-label="Primary">"##
        for (route, label, key, count) in [("review", "Review", "r", remaining), ("inbox", "Inbox", "i", 0), ("stacks", "Library", "l", stacks), ("subscriptions", "Shared", "s", followed)] {
            let active = route == "review"
            html += "<a class=\"nav-link\(active ? " active" : "")\" aria-current=\"\(active ? "page" : "false")\" href=\"/apps/seer/\(route)\"><span class=\"nav-label\"><span>\(label)</span><kbd class=\"nav-key\" aria-hidden=\"true\">g \(key)</kbd></span><span class=\"nav-count\">\(count)</span></a>"
        }
        html += #"</nav><nav class="utility-nav" aria-label="App"><a href="/apps/seer/activity" aria-current="false">Activity</a><a href="/apps/seer/settings" aria-current="false">Settings</a><button class="key-hint-button" type="button" data-key-help-open="" aria-label="Keyboard shortcuts"><kbd class="key">?</kbd> Keys</button></nav><div class="sidebar-foot">"#
        html += escape(our)
        html += #"</div></aside><div class="workspace"><div id="request-status" class="request-status" role="status" aria-label="Loading"></div><div class="content"><div class="hidden"></div>"#
        if remaining == 0 {
            html += ##"<section class="review-session" data-review="" data-remaining="0" hx-get="/apps/seer/review" hx-trigger="every 5s" hx-target="#seer-app" hx-select="#seer-app" hx-swap="outerHTML"><header class="session-bar"><h1 class="session-title">Review</h1></header><div class="review-done"><div class="done-block" data-fresh=""><h2 class="done-title">Nothing to review</h2><p class="done-copy">Every card is scheduled. Cards you miss return here on their own.</p><a class="button secondary" href="/apps/seer/stacks">Open library</a></div><div class="done-block" data-complete="" hidden=""><h2 class="done-title">Session complete</h2><p class="done-copy" data-complete-line=""></p><a class="button secondary" href="/apps/seer/stacks">Open library</a></div></div></section>"##
        } else {
            html += "<section class=\"review-session\" data-review=\"\" data-remaining=\"\(remaining)\"><script src=\"/apps/seer/rwkv-loader.js\"></script><header class=\"session-bar\"><h1 class=\"session-title\">Review</h1><p class=\"session-tally\"><span class=\"tally-done\" data-done=\"\" hidden=\"\"></span><span class=\"tally-left\">\(remaining) to go</span></p></header><div class=\"session-progress\" data-progress=\"\" hidden=\"\" aria-hidden=\"true\"><div class=\"session-progress-fill\" data-progress-fill=\"\"></div></div>"
            if let card { appendCard(card, epoch: epoch, headRevision: headRevision, to: &html) }
            else { html += "<div class=\"empty\">This review points to a card that is no longer available.</div>" }
            html += #"<p class="key-line"><span>space to flip · 1–4 to grade ·</span><button class="linkish" type="button" data-help-open="">? shortcuts</button></p></section>"#
        }
        html += keyboardHelp
        return html
    }

    private static let keyboardHelp: String = {
        var html = #"</div></div><dialog class="key-help" data-key-help="" aria-label="Keyboard shortcuts"><h2 class="key-title">Keyboard</h2><dl class="key-list">"#
        for (keys, text) in [
            (["space"], "Show the answer, then grade Good"), (["1", "2", "3", "4"], "Again · Hard · Good · Easy"),
            (["j", "k"], "Next · previous item"), (["l", "h", "o"], "Open · close · toggle the focused disclosure"),
            (["J", "K", "d", "u"], "Scroll line · half page"), (["g g", "g b", "G"], "Jump to top · bottom"),
            (["g r", "g i", "g l", "g s"], "Review · Inbox · Library · Shared"),
            (["z a", "z o", "z c", "z R", "z M"], "Toggle · open · close · expand all · collapse all"),
            (["i", "g a"], "Enter the focused form · open the Assistant"), (["esc"], "Back to the selected item · leave a field · hide the answer"),
            (["?"], "Open · close this help"),
        ] {
            html += #"<div class="key-row"><dt>"#
            for key in keys { html += #"<kbd class="key">\#(key)</kbd>"# }
            html += "</dt><dd>\(text)</dd></div>"
        }
        return html + #"</dl><form class="key-close" method="dialog"><button class="secondary" type="submit">Close</button></form></dialog></main></body></html>"#
    }()

    private static func appendCard(_ card: Card, epoch: String, headRevision: String?, to html: inout String) {
        let key = escape("\(card.owner)|\(card.stack)|\(card.item)")
        let title = escape(card.title)
        // Only the desk that checks answers has the route that reads the field.
        let route = headRevision == nil ? "answer" : "conditional-answer"
        let persist = escape(headRevision.map { "\(card.owner)|\(card.stack)|\(card.item)|\($0)" } ?? "\(card.owner)|\(card.stack)|\(card.item)")
        html += #"<div><article class="review-card" data-review-card="" tabindex="-1" data-key-item="review|\#(key)" aria-label="\#(title)"><header class="review-top"><div class="review-origin"><strong class="review-title">\#(title)</strong><span class="review-stack">\#(escape(card.origin))</span></div><span class="pill">box \#(escape(card.box))</span></header><div class="review-prompt">\#(escape(card.front))</div><details class="flip" data-persist="reveal|\#(persist)"><summary class="flip-bar"><span class="flip-show">Show answer</span><span class="flip-hide">Hide answer</span><kbd class="key-hint">space</kbd></summary><div class="review-answer">\#(escape(card.back))</div><div class="grade-row">"#
        for (i, grade) in ["again", "hard", "good", "easy"].enumerated() {
            html += ##"<form class="grade" method="post" action="/apps/seer/actions/\##(route)" hx-post="/apps/seer/actions/\##(route)" hx-target="#seer-app" hx-select="#seer-app" hx-swap="outerHTML show:top" hx-disabled-elt=".grade-row button" data-grade="\##(grade)">"##
            let revision = headRevision.map { [("head-revision", $0)] } ?? []
            for (name, value) in [("owner", card.owner), ("stack", card.stack), ("item", card.item)] + revision + [("answer", grade)] {
                html += #"<input type="hidden" name="\#(name)" value="\#(escape(value))" />"#
            }
            html += #"<button type="submit" class="grade-btn grade-\#(grade)"><span class="grade-name">\#(grade.capitalized)</span><kbd class="key-hint">\#(i + 1)</kbd></button><input type="hidden" name="operation-id" value="0x\#(i + 1)" /><input type="hidden" name="idempotency-epoch" value="\#(escape(epoch))" /></form>"#
        }
        html += #"</div></details></article><details class="assistant" data-persist="assist|\#(key)"><summary class="assistant-bar"><span class="assistant-label">Assistant</span><kbd class="key-hint">i</kbd></summary><div class="assistant-body"><section class="ai-card"><div><div class="hidden"></div><div class="hidden"></div><div><span class="hidden"></span></div><p class="muted"><a href="/apps/seer/settings">Connect an assistant in Settings</a> to ask questions about this card.</p></div></section></div></details></div>"#
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        for c in text.unicodeScalars {
            switch c {
            case "\"": result += "&quot;"
            case "&": result += "&amp;"
            case "'": result += "&#39;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: result.unicodeScalars.append(c)
            }
        }
        return result
    }
}
