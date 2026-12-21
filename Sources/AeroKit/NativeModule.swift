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

public struct ModuleVersion: Equatable, Sendable, CustomStringConvertible {
    private let triple: VersionTriple

    public init(_ raw: String) throws {
        guard let triple = VersionTriple.parse(raw) else {
            throw NativeModuleError.invalidVersion(raw)
        }
        self.triple = triple
    }

    public var description: String {
        "\(triple.major).\(triple.minor).\(triple.patch)"
    }

    package func isAtLeast(_ minimum: ModuleVersion) -> Bool {
        triple.isAtLeast(minimum.triple)
    }
}

public struct NativeManifest: Equatable, Sendable {
    public let module: ModuleID
    public let minVersion: ModuleVersion

    static func interpret(contentType: String?, body: Data) -> NativeManifest? {
        if isHTML(contentType) { return nil }
        return try? parse(body)
    }

    package static func parse(_ body: Data) throws -> NativeManifest {
        guard case let .object(fields) = try JSONValue.parse(body) else {
            throw AeroError.invalidJSON("expected a manifest object")
        }
        guard case let .string(name) = fields["module"] else {
            throw AeroError.invalidJSON("module must be a string")
        }
        guard case let .string(version) = fields["minVersion"] else {
            throw AeroError.invalidJSON("minVersion must be a string")
        }
        return try NativeManifest(module: ModuleID(name), minVersion: ModuleVersion(version))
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

public struct BuiltInBinding: Sendable {
    public let desk: Term
    public let module: ModuleID
    public let minDocket: DocketVersion

    public init(desk: String, module: String, minDocket: String) throws {
        self.desk = try Term(desk)
        self.module = try ModuleID(module)
        guard let version = DocketVersion(minDocket), version.triple != nil else {
            throw NativeModuleError.invalidVersion(minDocket)
        }
        self.minDocket = version
    }
}

public struct NativeRegistry: Sendable {
    private let modules: [ModuleID: any NativeModule]
    private let builtIns: [Term: BuiltInBinding]

    public init(_ modules: [any NativeModule], builtIns: [BuiltInBinding] = []) throws {
        var indexed: [ModuleID: any NativeModule] = [:]
        for module in modules {
            if indexed[module.id] != nil {
                throw NativeModuleError.duplicate(module.id)
            }
            indexed[module.id] = module
        }
        self.modules = indexed
        var bound: [Term: BuiltInBinding] = [:]
        for binding in builtIns {
            if bound[binding.desk] != nil {
                throw NativeModuleError.duplicateBinding(binding.desk.value)
            }
            bound[binding.desk] = binding
        }
        self.builtIns = bound
    }

    public func resolve(charge: Charge, manifest: NativeManifest?) -> (any NativeModule)? {
        guard charge.manifestPath != nil else { return nil }
        if let manifest, let module = modules[manifest.module], module.version.isAtLeast(manifest.minVersion) {
            return module
        }
        guard let binding = builtIns[charge.desk],
              let module = modules[binding.module],
              let version = charge.version,
              version.isAtLeast(binding.minDocket)
        else { return nil }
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
    case duplicateBinding(String)
}
