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

public struct ModuleVersion: Equatable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    public init(_ raw: String) throws {
        guard let triple = VersionTriple.parse(raw) else {
            throw NativeModuleError.invalidVersion(raw)
        }
        major = triple.major
        minor = triple.minor
        patch = triple.patch
    }

    func isAtLeast(_ minimum: ModuleVersion) -> Bool {
        if major != minimum.major { return major > minimum.major }
        if minor != minimum.minor { return minor > minimum.minor }
        return patch >= minimum.patch
    }
}

public struct NativeManifest: Equatable, Sendable {
    public let module: ModuleID
    public let minVersion: ModuleVersion

    static func interpret(contentType: String?, body: Data) -> NativeManifest? {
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
    var title: String? { get }
}

extension NativeModule {
    public var title: String? { nil }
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

    public func resolve(charge: Charge, manifest: NativeManifest?) -> (any NativeModule)? {
        guard charge.manifestPath != nil, let manifest, let module = modules[manifest.module] else {
            return nil
        }
        guard module.version.isAtLeast(manifest.minVersion) else { return nil }
        return module
    }

    public func labeled(_ charges: [Charge]) -> [Charge] {
        charges.map { charge in
            guard let id = try? ModuleID(charge.desk.value), let title = modules[id]?.title else { return charge }
            return charge.titled(title)
        }
    }
}

public enum NativeModuleError: Error, Equatable, Sendable {
    case invalidID(String)
    case invalidVersion(String)
    case duplicate(ModuleID)
}
