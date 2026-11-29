public struct Ship: Hashable, Sendable {
    public enum Class: String, Hashable, Sendable {
        case galaxy
        case star
        case planet
        case moon
        case comet
    }

    public let name: String
    private let obscured: UInt128
    public var clan: Class { Phonemes.clan(obscured) }

    /// Canonical little-endian noun atom, with no high zero bytes.
    public var atomBytes: [UInt8] {
        var atom = obscured
        if atom.hi == 0 {
            let low = UInt32(truncatingIfNeeded: atom.lo)
            if low >= 0x1_0000 {
                atom.lo = (atom.lo & 0xffff_ffff_0000_0000) | UInt64(Phonemes.planetAtom(low))
            }
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(Phonemes.byteLength(atom))
        while atom != UInt128() {
            bytes.append(UInt8(truncatingIfNeeded: atom.lo))
            atom = atom >> 8
        }
        return bytes
    }

    public var bare: String {
        String(name.dropFirst())
    }

    public init?(_ raw: String) {
        guard let value = Phonemes.obscured(raw), Phonemes.render(value) == raw else {
            return nil
        }
        name = raw
        obscured = value
    }
}

private enum Phonemes {
    // @p phoneme tables from urbit. The rendering, not the feistel, decides which names are canonical.
    static let prefixes = chunks(of: "dozmarbinwansamlitsighidfidlissogdirwacsabwissibrigsoldopmodfoglidhopdardorlorhodfolrintogsilmirholpaslacrovlivdalsatlibtabhanticpidtorbolfosdotlosdilforpilramtirwintadbicdifrocwidbisdasmidloprilnardapmolsanlocnovsitnidtipsicropwitnatpanminritpodmottamtolsavposnapnopsomfinfonbanmorworsipronnorbotwicsocwatdolmagpicdavbidbaltimtasmalligsivtagpadsaldivdactansidfabtarmonranniswolmispallasdismaprabtobrollatlonnodnavfignomnibpagsopralbilhaddocridmocpacravripfaltodtiltinhapmicfanpattaclabmogsimsonpinlomrictapfirhasbosbatpochactidhavsaplindibhosdabbitbarracparloddosbortochilmactomdigfilfasmithobharmighinradmashalraglagfadtopmophabnilnosmilfopfamdatnoldinhatnacrisfotribhocnimlarfitwalrapsarnalmoslandondanladdovrivbacpollaptalpitnambonrostonfodponsovnocsorlavmatmipfip")
    static let suffixes = chunks(of: "zodnecbudwessevpersutletfulpensytdurwepserwylsunrypsyxdyrnuphebpeglupdepdysputlughecryttyvsydnexlunmeplutseppesdelsulpedtemledtulmetwenbynhexfebpyldulhetmevruttylwydtepbesdexsefwycburderneppurrysrebdennutsubpetrulsynregtydsupsemwynrecmegnetsecmulnymtevwebsummutnyxrextebfushepbenmuswyxsymselrucdecwexsyrwetdylmynmesdetbetbeltuxtugmyrpelsyptermebsetdutdegtexsurfeltudnuxruxrenwytnubmedlytdusnebrumtynseglyxpunresredfunrevrefmectedrusbexlebduxrynnumpyxrygryxfeptyrtustyclegnemfermertenlusnussyltecmexpubrymtucfyllepdebbermughuttunbylsudpemdevlurdefbusbeprunmelpexdytbyttyplevmylwedducfurfexnulluclennerlexrupnedlecrydlydfenwelnydhusrelrudneshesfetdesretdunlernyrsebhulrylludremlysfynwerrycsugnysnyllyndyndemluxfedsedbecmunlyrtesmudnytbyrsenwegfyrmurtelreptegpecnelnevfes")
    static let prefixIndex = Dictionary(uniqueKeysWithValues: prefixes.enumerated().map { ($1, $0) })
    static let suffixIndex = Dictionary(uniqueKeysWithValues: suffixes.enumerated().map { ($1, $0) })

    /// `++fynd:ob`: invert the four-round permutation of the planet portion of a name.
    static func planetAtom(_ value: UInt32) -> UInt32 {
        let a: UInt32 = 65_535
        func inverse(_ n: UInt32) -> UInt32 {
            let quotient = n / a, remainder = n % a
            var left = quotient == a ? remainder : quotient
            var right = quotient == a ? quotient : remainder
            for i in (0..<4).reversed() {
                let modulus = i.isMultiple(of: 2) ? a : a + 1
                let delta = roundHash(left, seed: roundSeeds[i]) % modulus
                (left, right) = ((right + modulus - delta) % modulus, left)
            }
            return a * right + left
        }
        return 0x1_0000 + inverse(value - 0x1_0000)
    }

    private static let roundSeeds: [UInt32] = [0xb76d5eed, 0xee281300, 0x85bcae01, 0x4b387af7]

    /// `muk(seed, 2, half)`: MurmurHash3 x86_32 over exactly two little-endian bytes.
    private static func roundHash(_ half: UInt32, seed: UInt32) -> UInt32 {
        let k = half &* 0xcc9e2d51
        var h = seed ^ (((k << 15) | (k >> 17)) &* 0x1b873593) ^ 2
        h = (h ^ (h >> 16)) &* 0x85ebca6b
        h = (h ^ (h >> 13)) &* 0xc2b2ae35
        return h ^ (h >> 16)
    }

    static func obscured(_ raw: String) -> UInt128? {
        guard raw.first == "~" else { return nil }
        let body = String(raw.dropFirst())
        if body.count == 3, let index = suffixIndex[body] {
            return UInt128(lo: UInt64(index))
        }
        var pairs: [UInt16] = []
        for piece in body.split(separator: "-", omittingEmptySubsequences: false) {
            if piece.isEmpty { continue }
            guard piece.count == 6 else { return nil }
            let text = String(piece)
            let pre = String(text.prefix(3))
            let suf = String(text.suffix(3))
            guard let left = prefixIndex[pre], let right = suffixIndex[suf] else { return nil }
            pairs.append(UInt16((left << 8) | right))
        }
        guard !pairs.isEmpty else { return nil }
        var value = UInt128()
        for pair in pairs {
            value = (value << 16) | UInt128(lo: UInt64(pair))
        }
        return value
    }

    static func render(_ value: UInt128) -> String {
        if byteLength(value) <= 1 {
            return "~" + suffixes[Int(value.lo)]
        }
        var chunks: [UInt16] = []
        var rest = value
        while rest != UInt128() {
            chunks.append(UInt16(rest.lo & 0xffff))
            rest = rest >> 16
        }
        var text = syllable(chunks[0])
        for index in 1..<chunks.count {
            let separator = index.isMultiple(of: 4) ? "--" : "-"
            text = syllable(chunks[index]) + separator + text
        }
        return "~" + text
    }

    static func clan(_ value: UInt128) -> Ship.Class {
        let width = byteLength(value)
        if width <= 1 { return .galaxy }
        if width == 2 { return .star }
        if width <= 4 { return .planet }
        if width <= 8 { return .moon }
        return .comet
    }

    private static func syllable(_ log: UInt16) -> String {
        prefixes[Int((log >> 8) & 0xff)] + suffixes[Int(log & 0xff)]
    }

    static func byteLength(_ value: UInt128) -> Int {
        let bits = value.hi == 0 ? 64 - value.lo.leadingZeroBitCount : 128 - value.hi.leadingZeroBitCount
        return (bits + 7) / 8
    }

    private static func chunks(of text: String) -> [String] {
        stride(from: 0, to: text.count, by: 3).map { offset in
            let start = text.index(text.startIndex, offsetBy: offset)
            let end = text.index(start, offsetBy: 3)
            return String(text[start..<end])
        }
    }
}

private struct UInt128: Hashable, Sendable {
    var hi: UInt64 = 0
    var lo: UInt64 = 0

    static func << (value: UInt128, shift: Int) -> UInt128 {
        if shift <= 0 { return value }
        if shift >= 128 { return UInt128() }
        if shift >= 64 {
            return UInt128(hi: value.lo << (shift - 64), lo: 0)
        }
        return UInt128(
            hi: (value.hi << shift) | (value.lo >> (64 - shift)),
            lo: value.lo << shift
        )
    }

    static func >> (value: UInt128, shift: Int) -> UInt128 {
        if shift <= 0 { return value }
        if shift >= 128 { return UInt128() }
        if shift >= 64 {
            return UInt128(hi: 0, lo: value.hi >> (shift - 64))
        }
        return UInt128(
            hi: value.hi >> shift,
            lo: (value.lo >> shift) | (value.hi << (64 - shift))
        )
    }

    static func | (lhs: UInt128, rhs: UInt128) -> UInt128 {
        UInt128(hi: lhs.hi | rhs.hi, lo: lhs.lo | rhs.lo)
    }
}
