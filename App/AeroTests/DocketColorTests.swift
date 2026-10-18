import Testing
@testable import Aero

@Test func docketColorParsesSixHexDigits() {
    let color = DocketColor("0xd9.7706")
    #expect(color?.red == Double(0xd9) / 255)
    #expect(color?.green == Double(0x77) / 255)
    #expect(color?.blue == Double(0x06) / 255)
    #expect(DocketColor("") == nil)
}
