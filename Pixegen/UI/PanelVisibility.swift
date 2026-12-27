import Observation

/// Tab hides every floating panel (the tool rail, Align, Color and Swatches, Layers and the Navigator) and brings them
/// back as they were. Shared by every window, and not kept between launches, so the app never opens looking bare.
@MainActor @Observable
final class PanelVisibility {
    static let shared = PanelVisibility()
    var hidden = false
}
