import Foundation

/// A wasm module that implements the RWKV engine ABI in `RWKV.md` (`memory`, `alloc`, `load_weights`, `predict`, `output_len`) and always predicts `output`. The real loader can fetch, verify and run it end to end.
enum FakeRwkvEngine {
    static func module(predicting output: String) -> Data {
        let rows = Array(output.utf8)
        let i32: UInt8 = 0x7F
        let dataAt = 16
        let heap = 4096
        let types = vector([
            [0x60] + vector([[i32]]) + vector([[i32]]),
            [0x60] + vector([[i32], [i32]]) + vector([[i32]]),
            [0x60] + vector([]) + vector([[i32]]),
        ])
        let functions = vector([uleb(0), uleb(1), uleb(1), uleb(2)])
        let memory = vector([[0x00] + uleb(2)])
        let globals = vector([[i32, 0x01, 0x41] + sleb(heap) + [0x0B]])
        let exports = vector([
            name("memory") + [0x02] + uleb(0),
            name("alloc") + [0x00] + uleb(0),
            name("load_weights") + [0x00] + uleb(1),
            name("predict") + [0x00] + uleb(2),
            name("output_len") + [0x00] + uleb(3),
        ])
        let alloc = body(locals: vector([uleb(1) + [i32]]), code: [0x23, 0x00, 0x21, 0x01, 0x23, 0x00, 0x20, 0x00, 0x6A, 0x24, 0x00, 0x20, 0x01])
        let load = body(locals: vector([]), code: [0x41] + sleb(0))
        let predict = body(locals: vector([]), code: [0x41] + sleb(dataAt))
        let length = body(locals: vector([]), code: [0x41] + sleb(rows.count))
        let code = vector([alloc, load, predict, length])
        let data = vector([[0x00, 0x41] + sleb(dataAt) + [0x0B] + uleb(rows.count) + rows])
        let bytes: [UInt8] = [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]
            + section(1, types) + section(3, functions) + section(5, memory) + section(6, globals)
            + section(7, exports) + section(10, code) + section(11, data)
        return Data(bytes)
    }

    private static func uleb(_ value: Int) -> [UInt8] {
        var rest = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(rest & 0x7F)
            rest >>= 7
            if rest != 0 { byte |= 0x80 }
            out.append(byte)
        } while rest != 0
        return out
    }

    private static func sleb(_ value: Int) -> [UInt8] {
        var rest = value
        var out: [UInt8] = []
        while true {
            let byte = UInt8(rest & 0x7F)
            rest >>= 7
            if (rest == 0 && byte & 0x40 == 0) || (rest == -1 && byte & 0x40 != 0) {
                out.append(byte)
                return out
            }
            out.append(byte | 0x80)
        }
    }

    private static func vector(_ items: [[UInt8]]) -> [UInt8] { uleb(items.count) + items.flatMap { $0 } }
    private static func section(_ id: UInt8, _ body: [UInt8]) -> [UInt8] { [id] + uleb(body.count) + body }
    private static func name(_ text: String) -> [UInt8] { uleb(text.utf8.count) + Array(text.utf8) }

    private static func body(locals: [UInt8], code: [UInt8]) -> [UInt8] {
        let content = locals + code + [0x0B]
        return uleb(content.count) + content
    }
}
