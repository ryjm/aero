import AeroKit
import Testing
@testable import Aero

@Test(arguments: [
    ("~zod", ["zod"]),
    ("~nec", ["nec"]),
    ("~marzod", ["mar", "zod"]),
    ("~binzod", ["bin", "zod"]),
    ("~sampel-palnet", ["sam", "pel", "pal", "net"]),
    ("~ravmel-ropdyl", ["rav", "mel", "rop", "dyl"]),
    ("~master-littel-wolfur", ["lit", "tel", "wol", "fur"]),
    ("~mister-dister-dozzod-dozzod", ["doz", "zod", "doz", "zod"]),
    ("~hassun-hassel-pinrec-dilleg--sitmes-tolrus-lidmeg-marzod", []),
])
func sigilJSSymbolsInDrawingOrderAndTlonCometFallback(name: String, expected: [String]) throws {
    let ship = try #require(Ship(name))
    let symbols = ShipSigil.symbols(for: ship)
    #expect(symbols == expected)
    for symbol in symbols {
        let layers = try #require(SigilLayer.symbols[symbol])
        #expect(!layers.isEmpty)
    }
}
