import SwiftUI

typealias SeerPresentationCheck = @MainActor () -> Bool

/// Both the sheet binding and its late write checks read this selection, not the view value that built the sheet.
@MainActor @Observable final class SeerSheetSelection<Item: Identifiable> {
    var item: Item?

    var binding: Binding<Item?> { Binding(get: { self.item }, set: { self.item = $0 }) }

    func shows(_ selected: Item) -> Bool { item?.id == selected.id }
}
