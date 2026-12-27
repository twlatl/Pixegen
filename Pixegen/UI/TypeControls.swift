import SwiftUI
import AppKit

struct TypeControls: View {
    @Bindable var session: EditorSession
    private func value<T>(_ key: WritableKeyPath<LayerTextStyle, T>) -> Binding<T> {
        Binding(get: { session.currentTextStyle[keyPath: key] }, set: { value in
            session.changeTextStyle { $0[keyPath: key] = value }
        })
    }
    private func number(_ key: WritableKeyPath<LayerTextStyle, CGFloat>) -> Binding<Double> {
        Binding(get: { Double(session.currentTextStyle[keyPath: key]) }, set: { value in
            session.changeTextStyle { $0[keyPath: key] = CGFloat(value) }
        })
    }
    var body: some View {
        HStack(spacing: 12) {
            Text("Type").font(ToolHeaderStyle.titleFont)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    TypeFontPicker(fontName: Binding(get: {
                        guard let draft = session.textDraft else { return session.currentTextStyle.fontName }
                        let selection = draft.selection
                        if selection.length == 0 {
                            return draft.style.fontName(at: max(0, selection.location - 1))
                        }
                        // No single face: an empty title, so choosing the first letter's face still applies to the rest.
                        return draft.style.uniformFontName(in: selection) ?? ""
                    }, set: { name in
                        let selection = session.textDraft?.selection ?? NSRange()
                        session.changeTextStyle { $0.setFont(name, in: selection) }
                    }), preview: { step in
                        switch step {
                        case .show(let name): session.previewFont(name)
                        case .revert: session.endFontPreview()
                        case .keep: session.keepFontPreview()
                        }
                    })
                        .frame(width: 210).help("Font, with each family's weights and italics in its submenu")
                    TextField("Size", value: number(\.fontSize), format: .number).frame(width: 52)
                        .unitSuffix("px", scrubValue: value(\.fontSize), sensitivity: 1, range: 1...2000, step: 1)
                        .arrowSteps(value: { Double(session.currentTextStyle.fontSize) },
                                    change: { stepped in session.changeTextStyle { $0.fontSize = CGFloat(min(2000, max(1, stepped))) } })
                    ColorWell(title: "Text color", color: session.typeColor, session: session) { session.openTextColorPicker() }
                    HStack(spacing: 2) {
                        ForEach(TextAlignment.allCases, id: \.self) { alignment in
                            let selected = session.currentTextStyle.alignment == alignment
                            Button {
                                session.changeTextStyle { $0.alignment = alignment }
                            } label: {
                                Image(systemName: alignment == .left ? "text.alignleft" : alignment == .center ? "text.aligncenter" : "text.alignright")
                                    .frame(width: 30, height: 26)
                                    .background(selected ? Color.white.opacity(0.14) : .clear,
                                                in: RoundedRectangle(cornerRadius: 4))
                                    // Without this the glyph's own strokes are the only thing a click lands on.
                                    .contentShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                            .help("Align " + alignment.rawValue.lowercased())
                            .accessibilityLabel("Align " + alignment.rawValue.lowercased())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    Text("Tracking").scrubbable(sensitivity: 1, value: value(\.tracking), range: -100...1000, step: 1)
                    TextField("Tracking", value: number(\.tracking), format: .number).frame(width: 45)
                        .arrowSteps(value: { Double(session.currentTextStyle.tracking) },
                                    change: { stepped in session.changeTextStyle { $0.tracking = CGFloat(stepped) } })
                    Text("Leading").scrubbable(sensitivity: 1, value: value(\.leading), range: 0...5000, step: 1)
                    // 0 means Auto: the field is left empty so its "Auto" placeholder shows through.
                    TextField("Leading", text: Binding(get: {
                        let leading = session.currentTextStyle.leading
                        return leading > 0 ? String(Int(leading.rounded())) : ""
                    }, set: { typed in
                        let value = Double(typed.trimmingCharacters(in: .whitespaces)) ?? 0
                        session.changeTextStyle { $0.leading = CGFloat(max(0, min(5000, value))) }
                    }), prompt: Text("Auto"))
                        .frame(width: 52)
                        .arrowSteps(value: { Double(session.currentTextStyle.lineHeight) },
                                    change: { stepped in session.changeTextStyle { $0.leading = CGFloat(max(0, stepped)) } })
                        .help("Line height, baseline to baseline. Empty or 0 is Auto: 120% of the font size.")
                }
            }.scrollIndicators(.never)
            if session.currentTextStyle.path != nil {
                Button("Flip") { session.flipTextPath() }
                    .help("Move the text to the other side of its path, running the other way")
            }
            if session.textDraft != nil {
                Button("Cancel") { session.cancelText() }
                Button("Done") { _ = session.finishText() }
            } else {
                Button("Edit Text") { session.editActiveText() }.disabled(session.activeLayer?.liveText == nil)
            }
        }
        .textFieldStyle(.roundedBorder).padding(.horizontal, 18).toolHeaderBar()
        .disabled(session.document == nil || session.showsBusy)
    }
}

/// Keep the installed-font catalog out of SwiftUI's per-keystroke view updates.
/// The closed control needs only the current name; populate its menu on demand.
private struct TypeFontPicker: NSViewRepresentable {
    @Binding var fontName: String
    /// The open menu trying faces on the text: the one under the pointer, putting the text back, or keeping it.
    enum PreviewStep { case show(String), revert, keep }
    var preview: (PreviewStep) -> Void = { _ in }
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(fontName: $fontName, preview: preview) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = FixedWidthPopUpButton(frame: .zero, pullsDown: false)
        // The menu needs an item to open at all; the families replace it when it first does.
        button.addItem(withTitle: fontName)
        // The closed control names a face, which may sit in a submenu where a pop-up button can't select it.
        let cell = button.cell as? NSPopUpButtonCell
        cell?.usesItemFromMenu = false
        cell?.altersStateOfSelectedItem = false
        button.borderShape = .capsule
        // A long font name is cut off at its end rather than widening the control or scrolling its start away.
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.usesSingleLineMode = true
        button.cell?.alignment = .left
        button.setAccessibilityLabel("Font")
        button.menu?.delegate = context.coordinator
        Coordinator.prepareFonts()
        context.coordinator.button = button
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.fontName = $fontName
        context.coordinator.preview = preview
        button.isEnabled = isEnabled
        guard !context.coordinator.tracking else { return }
        context.coordinator.show(fontName)
    }

    /// Selected letters in more than one face: the menu says so with an item of its own at the top, which isn't a font.
    private static let multiple = "(Multiple)"
    private static func isMultiple(_ item: NSMenuItem?) -> Bool { item?.representedObject as? String == multiple }

    static func dismantleNSView(_ button: NSPopUpButton, coordinator: Coordinator) {
        button.menu?.delegate = nil
        for item in button.itemArray {
            item.target = nil
            item.submenu?.delegate = nil
            item.submenu?.items.forEach { $0.target = nil }
        }
    }

    /// The font list holds names of every length; the control keeps whatever width it is given, so choosing a long
    /// name can't stretch it — or leave it stretched once a short one is chosen again.
    final class FixedWidthPopUpButton: NSPopUpButton {
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
        }
    }

    final class Coordinator: NSObject, NSMenuDelegate {
        var fontName: Binding<String>
        var preview: (PreviewStep) -> Void
        weak var button: NSPopUpButton?
        var tracking = false
        private var loaded = false
        /// A face was chosen in the menu just closing, so its preview stays rather than being put back.
        private var chose = false

        init(fontName: Binding<String>, preview: @escaping (PreviewStep) -> Void) { self.fontName = fontName; self.preview = preview }

        /// Each face, loaded once for the app. Loading them all takes about half a second, so `prepareFonts` does it
        /// in the background when the Type bar first appears, ahead of the menu opening. Faces that can't draw their own
        /// name (symbol fonts) keep the menu's font, so the name stays readable; they're stored as nil.
        @MainActor private static var fonts: [String: NSFont?] = [:]
        @MainActor private static var preparing = false
        @MainActor static func styled(_ title: String, in face: String) -> NSAttributedString? {
            if fonts[face] == nil { fonts.updateValue(makeFont(face), forKey: face) }
            guard let font = fonts[face] ?? nil else { return nil }
            return NSAttributedString(string: title, attributes: [.font: font])
        }
        @MainActor static func prepareFonts() {
            guard !preparing, fonts.isEmpty else { return }
            preparing = true
            let names = NSFontManager.shared.availableFonts
            Task.detached(priority: .utility) {
                let made = Made(fonts: Dictionary(names.map { ($0, makeFont($0)) }, uniquingKeysWith: { first, _ in first }))
                await MainActor.run { fonts.merge(made.fonts) { current, _ in current } }
            }
        }
        /// Fonts are immutable, so they're safe to hand over to the main thread.
        private struct Made: @unchecked Sendable { let fonts: [String: NSFont?] }
        nonisolated private static func makeFont(_ face: String) -> NSFont? {
            guard let font = NSFont(name: face, size: NSFont.systemFontSize),
                  face.unicodeScalars.filter({ $0.properties.isAlphabetic }).allSatisfy({ font.coveredCharacterSet.contains($0) })
            else { return nil }
            return font
        }

        /// Names `face` on the closed control, and checks it in the menu along with its family.
        func show(_ face: String) {
            guard let button, let menu = button.menu else { return }
            let multiple = face.isEmpty
            if multiple != TypeFontPicker.isMultiple(menu.items.first) {
                if multiple {
                    let item = NSMenuItem(title: TypeFontPicker.multiple, action: nil, keyEquivalent: "")
                    item.representedObject = TypeFontPicker.multiple
                    menu.insertItem(item, at: 0)
                } else {
                    menu.removeItem(at: 0)
                }
            }
            var selected = multiple ? menu.items.first : nil
            for item in menu.items where !TypeFontPicker.isMultiple(item) {
                var holds = item.representedObject as? String == face
                for member in item.submenu?.items ?? [] {
                    let chosen = member.representedObject as? String == face
                    member.state = chosen ? .on : .off
                    holds = holds || chosen
                }
                item.state = holds ? .on : .off
                if holds { selected = item }
            }
            // The menu opens with the selected item over the control.
            button.select(selected)
            let title = multiple ? TypeFontPicker.multiple : face
            let shown = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            if !multiple { shown.attributedTitle = Self.styled(title, in: face) }
            (button.cell as? NSPopUpButtonCell)?.menuItem = shown
            button.setAccessibilityValue(title)
            button.needsDisplay = true
        }

        private func item(_ title: String, face: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = face
            item.attributedTitle = Self.styled(title, in: face)
            return item
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard menu === button?.menu else { return }
            let selected = fontName.wrappedValue
            if !loaded {
                var families = FontFamily.installed()
                // A face the text uses but this Mac doesn't list, such as a missing one, still has its place.
                if !selected.isEmpty, !families.contains(where: { $0.faces.contains { $0.name == selected } }) {
                    families.append(FontFamily(name: selected, faces: [.init(name: selected, style: "", weight: 5, italic: false)]))
                    families.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }
                menu.removeAllItems()
                for family in families {
                    let parent = item(family.name, face: family.regular.name)
                    if family.faces.count > 1 {
                        // The family only opens its faces; its own face is what pointing at it previews.
                        parent.action = nil
                        parent.target = nil
                        let submenu = NSMenu(title: family.name)
                        submenu.delegate = self
                        for face in family.faces { submenu.addItem(item(face.style, face: face.name)) }
                        parent.submenu = submenu
                    }
                    menu.addItem(parent)
                }
                loaded = true
            }
            show(selected)
        }

        // Submenus report these too; only the whole menu opening and closing counts.
        func menuWillOpen(_ menu: NSMenu) { if menu === button?.menu { tracking = true } }
        func menuDidClose(_ menu: NSMenu) {
            guard menu === button?.menu else { return }
            tracking = false
            // A choice may be reported just after the menu closes: put the text back only if none came.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !self.chose { self.preview(.revert) }
                self.chose = false
                self.show(self.fontName.wrappedValue)
            }
        }
        /// Only a face previews. Nothing highlighted (the pointer off the list, or the menu closing on a click) leaves the
        /// last face showing: reverting there flashed the old face just before the chosen one landed.
        func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
            if let item, !TypeFontPicker.isMultiple(item), let face = item.representedObject as? String {
                preview(.show(face))
            }
        }

        @objc func choose(_ item: NSMenuItem) {
            // The text already shows the face under the pointer: keep it as it is, so it doesn't flash back.
            chose = true
            preview(.keep)
            guard let selected = item.representedObject as? String, selected != fontName.wrappedValue else { return }
            fontName.wrappedValue = selected
        }
    }
}

/// One family in the font menu, with the faces its submenu lists.
struct FontFamily {
    struct Face {
        /// The PostScript name, which is what text is set in.
        let name: String
        let style: String
        /// AppKit's 0...15 scale, where 5 is regular.
        let weight: Int
        let italic: Bool
    }
    let name: String
    let faces: [Face]

    /// The face that stands for the family: upright and as near regular weight as it comes.
    var regular: Face {
        func distance(_ face: Face) -> (Int, Int, Int) {
            (face.italic ? 1 : 0, abs(face.weight - 5), ["Regular", "Roman", "Book"].contains(face.style) ? 0 : 1)
        }
        return faces.min { distance($0) < distance($1) }!
    }

    static func installed() -> [FontFamily] {
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.compactMap { family in
            let faces = (manager.availableMembers(ofFontFamily: family) ?? []).compactMap { member -> Face? in
                guard member.count >= 4, let name = member[0] as? String, let style = member[1] as? String,
                      let weight = member[2] as? Int, let traits = member[3] as? UInt else { return nil }
                return Face(name: name, style: style, weight: weight,
                            italic: NSFontTraitMask(rawValue: traits).contains(.italicFontMask))
            }
            return faces.isEmpty ? nil : FontFamily(name: manager.localizedName(forFamily: family, face: nil), faces: faces)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
