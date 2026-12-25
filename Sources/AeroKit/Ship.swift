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
        guard let value = Phonemes.obscured(raw) else { return nil }
        name = raw
        obscured = value
    }
}

private enum Phonemes {
    // @p phoneme tables from urbit. The rendering, not the feistel, decides which names are canonical.
    private static let prefixIndex = index("dozmarbinwansamlitsighidfidlissogdirwacsabwissibrigsoldopmodfoglidhopdardorlorhodfolrintogsilmirholpaslacrovlivdalsatlibtabhanticpidtorbolfosdotlosdilforpilramtirwintadbicdifrocwidbisdasmidloprilnardapmolsanlocnovsitnidtipsicropwitnatpanminritpodmottamtolsavposnapnopsomfinfonbanmorworsipronnorbotwicsocwatdolmagpicdavbidbaltimtasmalligsivtagpadsaldivdactansidfabtarmonranniswolmispallasdismaprabtobrollatlonnodnavfignomnibpagsopralbilhaddocridmocpacravripfaltodtiltinhapmicfanpattaclabmogsimsonpinlomrictapfirhasbosbatpochactidhavsaplindibhosdabbitbarracparloddosbortochilmactomdigfilfasmithobharmighinradmashalraglagfadtopmophabnilnosmilfopfamdatnoldinhatnacrisfotribhocnimlarfitwalrapsarnalmoslandondanladdovrivbacpollaptalpitnambonrostonfodponsovnocsorlavmatmipfip")
    private static let suffixIndex = index("zodnecbudwessevpersutletfulpensytdurwepserwylsunrypsyxdyrnuphebpeglupdepdysputlughecryttyvsydnexlunmeplutseppesdelsulpedtemledtulmetwenbynhexfebpyldulhetmevruttylwydtepbesdexsefwycburderneppurrysrebdennutsubpetrulsynregtydsupsemwynrecmegnetsecmulnymtevwebsummutnyxrextebfushepbenmuswyxsymselrucdecwexsyrwetdylmynmesdetbetbeltuxtugmyrpelsyptermebsetdutdegtexsurfeltudnuxruxrenwytnubmedlytdusnebrumtynseglyxpunresredfunrevrefmectedrusbexlebduxrynnumpyxrygryxfeptyrtustyclegnemfermertenlusnussyltecmexpubrymtucfyllepdebbermughuttunbylsudpemdevlurdefbusbeprunmelpexdytbyttyplevmylwedducfurfexnulluclennerlexrupnedlecrydlydfenwelnydhusrelrudneshesfetdesretdunlernyrsebhulrylludremlysfynwerrycsugnysnyllyndyndemluxfedsedbecmunlyrtesmudnytbyrsenwegfyrmurtelreptegpecnelnevfes")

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

    /// The value `raw` spells, if `raw` is how Urbit prints it.
    static func obscured(_ raw: String) -> UInt128? {
        let length = raw.utf8.count, pairs = length / 7
        var letters = raw.utf8.makeIterator()
        func syllable(_ index: [UInt32: UInt8]) -> UInt64? {
            guard let a = letters.next(), let b = letters.next(), let c = letters.next() else { return nil }
            return index[key(a, b, c)].map(UInt64.init)
        }
        guard letters.next() == UInt8(ascii: "~"), pairs <= 8 else { return nil }
        if length == 4 { return syllable(suffixIndex).map { UInt128(lo: $0) } }
        var value = UInt128()
        for left in (0..<pairs).reversed() {
            guard let prefix = syllable(prefixIndex), let suffix = syllable(suffixIndex) else { return nil }
            value = (value << 16) | UInt128(lo: prefix << 8 | suffix)
            let dashes = left == 0 ? 0 : left.isMultiple(of: 4) ? 2 : 1
            for _ in 0..<dashes where letters.next() != UInt8(ascii: "-") { return nil }
        }
        return letters.next() == nil && byteLength(value) > max(1, 2 * pairs - 2) ? value : nil
    }

    static func clan(_ value: UInt128) -> Ship.Class {
        let width = byteLength(value)
        if width <= 1 { return .galaxy }
        if width == 2 { return .star }
        if width <= 4 { return .planet }
        if width <= 8 { return .moon }
        return .comet
    }

    static func byteLength(_ value: UInt128) -> Int {
        let bits = value.hi == 0 ? 64 - value.lo.leadingZeroBitCount : 128 - value.hi.leadingZeroBitCount
        return (bits + 7) / 8
    }

    private static func index(_ syllables: String) -> [UInt32: UInt8] {
        let letters = Array(syllables.utf8)
        return Dictionary(uniqueKeysWithValues: (0...UInt8.max).map { number in
            let at = Int(number) * 3
            return (key(letters[at], letters[at + 1], letters[at + 2]), number)
        })
    }

    private static func key(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt32 {
        UInt32(a) << 16 | UInt32(b) << 8 | UInt32(c)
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
