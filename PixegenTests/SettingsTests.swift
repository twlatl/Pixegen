import SwiftUI
import Testing
@testable import Pixegen

/// Settings: appearance, the installed version, and when updates were last looked for.
@MainActor struct SettingsTests {
    @Test func appearanceOffersSystemLightAndDark() {
        #expect(PixegenAppearance.allCases.map(\.rawValue) == ["System", "Light", "Dark"])
        #expect(PixegenAppearance.system.colorScheme == nil)
        #expect(PixegenAppearance.light.colorScheme == .light)
        #expect(PixegenAppearance.dark.colorScheme == .dark)
        #expect(PixegenAppearance.light.nsAppearance?.name == .aqua)
        #expect(PixegenAppearance.dark.nsAppearance?.name == .darkAqua)
        #expect(PixegenAppearance.system.nsAppearance == nil)
    }

    @Test func aMissingChoiceStaysDark() {
        let key = PixegenAppearance.defaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        #expect(PixegenAppearance.saved == .dark)
    }

    @Test func updatesShowTheInstalledVersionAndWhenTheyWereLastChecked() {
        #expect(SoftwareUpdate.installedVersion().hasPrefix("1.0b1 ("))
        #expect(SoftwareUpdate.lastChecked(nil) == "Never")
        #expect(SoftwareUpdate.lastChecked(Date(timeIntervalSince1970: 1_800_000_000)) != "Never")
    }
}
