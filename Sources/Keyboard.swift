import AppKit

final class StudioWindow: NSWindow {
    weak var studio: Studio?
    private var movingKey: UInt16?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if !event.isARepeat || movingKey != event.keyCode { finishMove() }
            if handleArrow(event) { return }
            finishMove()
        case .keyUp where movingKey == event.keyCode:
            finishMove()
            return
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            finishMove()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        finishMove()
        super.resignKey()
    }

    private func finishMove() {
        guard movingKey != nil else { return }
        movingKey = nil
        studio?.end()
    }

    private func handleArrow(_ event: NSEvent) -> Bool {
        guard let studio, isKeyWindow, NSApp.modalWindow == nil, attachedSheet == nil,
              NSEvent.pressedMouseButtons == 0,
              !(firstResponder is NSText || firstResponder is NSTextField ||
                firstResponder is NSSlider || firstResponder is NSSegmentedControl),
              event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta: (Int, Int)
        switch event.specialKey {
        case .leftArrow: delta = (-step, 0)
        case .rightArrow: delta = (step, 0)
        case .upArrow: delta = (0, -step)
        case .downArrow: delta = (0, step)
        default: return false
        }
        if movingKey == nil {
            studio.begin()
            movingKey = event.keyCode
        }
        return studio.nudge(dx: delta.0, dy: delta.1)
    }
}
