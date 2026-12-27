import Testing
@testable import Pixegen

@MainActor
struct FontMenuTests {
    @Test func facesAreGroupedUnderTheirFamily() throws {
        let families = FontFamily.installed()
        let helvetica = try #require(families.first { $0.name == "Helvetica" })
        #expect(helvetica.faces.contains { $0.name == "Helvetica-Bold" && $0.style == "Bold" })
        #expect(!helvetica.faces.contains { $0.name.hasPrefix("HelveticaNeue") })
        #expect(helvetica.regular.name == "Helvetica")
        #expect(families.filter { $0.name == "Helvetica" }.count == 1)
    }

    @Test func theFamilyStandsForItsUprightRegularFace() {
        let family = FontFamily(name: "Sample", faces: [
            .init(name: "Sample-Light", style: "Light", weight: 3, italic: false),
            .init(name: "Sample-Italic", style: "Italic", weight: 5, italic: true),
            .init(name: "Sample-Regular", style: "Regular", weight: 5, italic: false),
        ])
        #expect(family.regular.name == "Sample-Regular")
    }
}
