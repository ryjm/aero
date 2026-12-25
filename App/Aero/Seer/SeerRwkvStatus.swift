struct SeerRwkvStatus: Decodable, Sendable {
    let enabled: Bool
    let fresh: Bool

    var ordering: String {
        guard enabled else { return "Ordered by SM-2" }
        return fresh ? "Ordered by RWKV" : "Ordered by SM-2 until RWKV predictions arrive"
    }
}
