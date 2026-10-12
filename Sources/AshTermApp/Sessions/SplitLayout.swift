/// How panes of one tab are arranged: a tree of splits with sessions at the leaves.
enum SplitAxis {
    /// Panes next to each other (⌘D).
    case sideBySide
    /// Panes above each other (⌘⇧D).
    case stacked
}

indirect enum SplitNode: Equatable, Identifiable {
    case pane(String)
    case split(SplitAxis, [SplitNode])

    /// Stable across re-layouts as long as the subtree keeps its first pane.
    var id: String { paneIDs.first ?? "" }

    /// Pane IDs in reading order: left to right, top to bottom.
    var paneIDs: [String] {
        switch self {
        case .pane(let id): [id]
        case .split(_, let children): children.flatMap(\.paneIDs)
        }
    }

    /// Adds `newID` right after `target`. Splitting along the parent's axis adds a sibling
    /// instead of nesting, so three side-by-side panes get equal room.
    func inserting(_ newID: String, after target: String, axis: SplitAxis) -> SplitNode {
        switch self {
        case .pane(let id):
            return id == target ? .split(axis, [self, .pane(newID)]) : self
        case .split(let ownAxis, var children):
            if ownAxis == axis, let index = children.firstIndex(of: .pane(target)) {
                children.insert(.pane(newID), at: index + 1)
                return .split(ownAxis, children)
            }
            return .split(ownAxis, children.map { $0.inserting(newID, after: target, axis: axis) })
        }
    }

    /// The tree without `id`; splits left with one child collapse into it. `nil` if empty.
    func removing(_ id: String) -> SplitNode? {
        switch self {
        case .pane(let paneID):
            return paneID == id ? nil : self
        case .split(let axis, let children):
            let remaining = children.compactMap { $0.removing(id) }
            switch remaining.count {
            case 0: return nil
            case 1: return remaining[0]
            default: return .split(axis, remaining)
            }
        }
    }
}
