import AeroKit
import Foundation

@main
enum AeroCheck {
    static let usage = """
    Usage: aero-check MODULE VERSION FILE
           aero-check MODULE VERSION --desk DESK

    Check a compiled module against a local aero.json or the manifest served by a ship.
    --desk reads AERO_SHIP_URL and AERO_SHIP_CODE from the environment.
    """

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] || args == ["-h"] {
            print(usage)
            return
        }
        guard (args.count == 3 && args[2] != "--desk") || (args.count == 4 && args[2] == "--desk") else {
            fail(usage, status: 2)
        }
        guard let id = try? ModuleID(args[0]) else { fail("MODULE must be a lowercase Urbit term.", status: 2) }
        guard let version = try? ModuleVersion(args[1]) else { fail("VERSION must look like 1.0.0.", status: 2) }

        let manifest: NativeManifest
        if args.count == 4 {
            guard let desk = try? Term(args[3]) else { fail("DESK must be a lowercase Urbit term.", status: 2) }
            manifest = await servedManifest(for: desk)
        } else {
            let file = args[2]
            do {
                manifest = try NativeManifest.parse(Data(contentsOf: URL(fileURLWithPath: file)))
            } catch NativeModuleError.invalidID {
                fail("\(file): module must match [a-z][a-z0-9-]*.")
            } catch NativeModuleError.invalidVersion {
                fail("\(file): minVersion needs three decimal integers without leading zeros.")
            } catch AeroError.invalidJSON(let reason) {
                fail("\(file): \(reason).")
            } catch {
                fail("Cannot read \(file): \(error.localizedDescription)")
            }
        }

        guard manifest.module == id else {
            fail("The manifest requests \(manifest.module.value), not \(id.value).")
        }
        guard version.isAtLeast(manifest.minVersion) else {
            fail("\(id.value) \(version) is too old. The manifest requires \(manifest.minVersion).")
        }
        print("Compatible: \(id.value) \(version) (minimum \(manifest.minVersion)).")
    }

    static func servedManifest(for desk: Term) async -> NativeManifest {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["AERO_SHIP_URL"], let url = URL(string: address),
              let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil,
              url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { fail("Set AERO_SHIP_URL to the ship's HTTPS origin or a loopback HTTP origin.", status: 2) }
        guard let code = env["AERO_SHIP_CODE"], !code.isEmpty else {
            fail("Set AERO_SHIP_CODE to the result of +code.", status: 2)
        }
        let session = AeroSession(shipURL: url)
        do {
            try await session.login(code: code)
            let charges = try await session.charges()
            guard let charge = charges.first(where: { $0.desk == desk }) else {
                fail("Docket did not list %\(desk.value). Check the desk name and installation.")
            }
            guard let path = charge.manifestPath else {
                fail("Docket is not serving %\(desk.value). Check its href and install state.")
            }
            print("Checking \(path)")
            let manifest = try await session.nativeManifest(for: charge)
            try await session.close()
            guard let manifest else {
                fail("No usable manifest at \(path). Check for a redirect, 404, HTML, or invalid JSON.")
            }
            return manifest
        } catch AeroError.loginRejected {
            fail("The ship rejected sign-in. Check its URL and +code.")
        } catch AeroError.http(let status, _) where status > 0 {
            fail("Ship request failed with HTTP \(status).")
        } catch {
            fail("Could not read the ship's manifest. Check the connection and Docket.")
        }
    }

    static func fail(_ message: String, status: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(status)
    }
}
