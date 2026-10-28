import Foundation
import Testing
import UIKit

@Test @MainActor func builtAppCarriesWhatAppStoreConnectChecks() throws {
    let bundle = Bundle.main
    let info = try #require(bundle.infoDictionary)
    #expect(info["ITSAppUsesNonExemptEncryption"] as? Bool == false)
    #expect((info["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false)

    let icons = try #require(info["CFBundleIcons"] as? [String: Any])
    let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
    #expect(primary["CFBundleIconName"] as? String == "AppIcon")
    let iconFiles = try #require(primary["CFBundleIconFiles"] as? [String])
    #expect(!iconFiles.isEmpty)
    for file in iconFiles {
        #expect(UIImage(named: file, in: bundle, with: nil) != nil, "\(file)")
    }

    let url = try #require(bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
    let manifest = try #require(plist as? [String: Any])
    #expect(manifest["NSPrivacyTracking"] as? Bool == false)
    #expect((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    let accessed = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    let defaults = accessed.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" }
    #expect((defaults?["NSPrivacyAccessedAPITypeReasons"] as? [String])?.contains("CA92.1") == true)
}
