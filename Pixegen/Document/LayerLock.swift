import Foundation

/// A locked layer can't be edited, moved or deleted until it's unlocked; a locked folder locks all it holds. It can
/// still be selected, shown and hidden, renamed, reordered, copied and duplicated, and the whole canvas can still be
/// resized, cropped, rotated and flipped, taking locked layers with it.
extension CanvasDocument {
    /// Locked layers, and everything inside locked folders.
    var lockedLayerIDs: Set<UUID> {
        let locked = Set(layers.filter(\.isLocked).map(\.id))
        guard !locked.isEmpty else { return [] }
        let parents = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0.parentID) })
        return Set(layers.map(\.id).filter { id in
            var current: UUID? = id
            for _ in 0..<64 {
                guard let next = current else { return false }
                if locked.contains(next) { return true }
                current = parents[next] ?? nil
            }
            return false
        })
    }

    /// The first locked layer of `before` that this document has changed or no longer holds.
    func brokenLock(since before: CanvasDocument) -> ImageLayer? {
        let locked = before.lockedLayerIDs
        guard !locked.isEmpty else { return nil }
        let now = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0) })
        return before.layers.first { old in
            guard locked.contains(old.id) else { return false }
            guard var new = now[old.id] else { return true }
            // What a lock leaves free.
            new.isLocked = old.isLocked
            new.isVisible = old.isVisible
            new.name = old.name
            new.parentID = old.parentID
            return new != old
        }
    }
}

extension EditorSession {
    func isLocked(_ id: UUID) -> Bool { document?.lockedLayerIDs.contains(id) == true }

    /// Whether any of `ids`, or anything inside one of them, is locked.
    func holdsLockedLayer(_ ids: Set<UUID>) -> Bool {
        guard let locked = document?.lockedLayerIDs, !locked.isEmpty else { return false }
        return ids.contains { locked.contains($0) || !descendantIDs(of: $0).isDisjoint(with: locked) }
    }

    /// Whether what's selected, and so what an edit would act on, takes in a locked layer.
    var selectionHoldsLockedLayer: Bool { holdsLockedLayer(selectedLayerIDs.union(activeLayerID.map { [$0] } ?? [])) }

    static func lockedMessage(_ name: String) -> String {
        "“\(name)” is locked. Unlock it in the Layers panel to change it."
    }

    /// The lock icon in the Layers panel. One undo step.
    func toggleLayerLock(_ id: UUID) {
        guard canEditLayers, let index = document?.layers.firstIndex(where: { $0.id == id }) else { return }
        beginEdit(document?.layers[index].isLocked == true ? "Unlock Layer" : "Lock Layer")
        defer { endEdit() }
        document?.layers[index].isLocked.toggle()
    }
}
