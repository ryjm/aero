import Foundation

public struct ModuleID: Hashable, Sendable {
    public let value: String

    public init(_ raw: String) throws {
        do {
            try Term.check(raw)
        } catch {
            throw NativeModuleError.invalidID(raw)
        }
        value = raw
    }
}

public struct ModuleVersion: Hashable, Sendable, Comparable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(_ raw: String) throws {
        guard let triple = VersionTriple.parse(raw) else {
            throw NativeModuleError.invalidVersion(raw)
        }
        major = triple.major
        minor = triple.minor
        patch = triple.patch
    }

    public static func < (lhs: ModuleVersion, rhs: ModuleVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct NativeManifest: Equatable, Sendable {
    public let module: ModuleID
    public let minVersion: ModuleVersion

    public static func interpret(contentType: String?, body: Data) -> NativeManifest? {
        if Self.isHTML(contentType) { return nil }
        guard let json = try? JSONValue.parse(body),
              case let .object(fields) = json,
              case let .string(name) = fields["module"],
              case let .string(rawVersion) = fields["minVersion"],
              let module = try? ModuleID(name),
              let minVersion = try? ModuleVersion(rawVersion)
        else { return nil }
        return NativeManifest(module: module, minVersion: minVersion)
    }

    private static func isHTML(_ contentType: String?) -> Bool {
        guard let contentType else { return false }
        let media = contentType.split(separator: ";", maxSplits: 1).first ?? ""
        return media.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "text/html"
    }
}

public protocol NativeModule: Sendable {
    var id: ModuleID { get }
    var version: ModuleVersion { get }
}

public struct NativeRegistry: Sendable {
    private let modules: [ModuleID: any NativeModule]

    public init(_ modules: [any NativeModule]) throws {
        var indexed: [ModuleID: any NativeModule] = [:]
        for module in modules {
            if indexed[module.id] != nil {
                throw NativeModuleError.duplicate(module.id)
            }
            indexed[module.id] = module
        }
        self.modules = indexed
    }

    public func resolve(charge: Charge, manifest: NativeManifest?) -> NativeResolution {
        guard charge.manifestPath != nil, let manifest, let module = modules[manifest.module] else {
            return .web
        }
        guard module.version >= manifest.minVersion else { return .web }
        return .native(module)
    }
}

public enum NativeResolution: Sendable {
    case native(any NativeModule)
    case web
}

public enum NativeModuleError: Error, Equatable, Sendable {
    case invalidID(String)
    case invalidVersion(String)
    case duplicate(ModuleID)
}
