import Testing
@testable import Aero

@Test func docketColorParsesSixHexDigits() {
    let color = DocketColor("0xd9.7706")
    #expect(color?.red == Double(0xd9) / 255)
    #expect(color?.green == Double(0x77) / 255)
    #expect(color?.blue == Double(0x06) / 255)
    #expect(DocketColor("") == nil)
}

@Test func docketContrastFlagsTilesThatWouldVanishIntoThePanel() {
    #expect(DocketColor("0xee.ee.ee")!.contrast(with: .shoreLight) < 3)
    #expect(DocketColor("0x35.5f.8a")!.contrast(with: .shoreLight) >= 3)
    #expect(DocketColor("0x1a.1a.1a")!.contrast(with: .shoreLight) >= 3)
    #expect(DocketColor("0x1a.1a.1a")!.contrast(with: .shoreDark) < 3)
    #expect(DocketColor("0x35.5f.8a")!.contrast(with: .shoreDark) < 3)
    #expect(DocketColor("0xee.ee.ee")!.contrast(with: .shoreDark) >= 3)
    #expect(DocketColor("0xd9.77.06")!.contrast(with: .shoreDark) >= 3)
}

@Test func docketContrastMatchesWCAGForBlackAndWhite() {
    let black = DocketColor("0x00.00.00")!
    let white = DocketColor("0xff.ff.ff")!
    #expect(abs(black.contrast(with: white) - 21) < 0.01)
    #expect(abs(white.contrast(with: white) - 1) < 0.01)
}

@Test func legibleTilesKeepTheirHueAndClearFourAndAHalfToOne() {
    for raw in ["0xee.ee.ee", "0xd4.e8.d9", "0xb4.f0.e4", "0x35.5f.8a", "0x1a.1a.1a", "0xd9.77.06"] {
        let swatch = DocketColor(raw)!
        for panel in [DocketColor.shoreLight, .shoreDark] {
            let tile = swatch.legible(on: panel)
            #expect(tile.contrast(with: panel) >= 4.5, "\(raw)")
            if swatch.contrast(with: panel) >= 4.5 {
                #expect(tile == swatch)
            }
        }
    }
    let grey = DocketColor("0xee.ee.ee")!.legible(on: .shoreLight)
    #expect(grey.red == grey.green && grey.green == grey.blue)
    #expect(grey.luminance < DocketColor("0xee.ee.ee")!.luminance)
}

@Test func headlineScrimKeepsWhiteTextLegibleOverTheBrightestFoam() {
    let white = DocketColor(red: 1, green: 1, blue: 1)
    for veil in [OceanScrim.lightVeil, OceanScrim.darkVeil] {
        #expect(white.contrast(with: OceanScrim.backdrop(over: white, veil: veil)) >= 4.5)
    }
}
