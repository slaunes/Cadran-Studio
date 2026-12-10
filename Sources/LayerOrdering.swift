import Foundation

extension Studio {
    @discardableResult
    func moveLayer(_ id: UUID, relativeTo target: UUID, inFront: Bool) -> Bool {
        guard id != target,
              let sourceIndex = face.layers.firstIndex(where: { $0.id == id }),
              let targetIndex = face.layers.firstIndex(where: { $0.id == target }) else { return false }

        let targetAfterRemoval = targetIndex - (sourceIndex < targetIndex ? 1 : 0)
        let destination = targetAfterRemoval + (inFront ? 1 : 0)
        if destination != sourceIndex {
            change { face in
                let layer = face.layers.remove(at: sourceIndex)
                face.layers.insert(layer, at: destination)
            }
        }
        return true
    }
}
