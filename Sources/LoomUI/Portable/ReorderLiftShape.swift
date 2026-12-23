import Foundation

struct ReorderLiftShape: Equatable {
    let card: CGRect?
    let radius: CGFloat

    init(slot: CGRect, card frame: CGRect?, cornerRadius: CGFloat) {
        guard let frame else {
            card = nil
            radius = 0
            return
        }
        let inner = frame.offsetBy(dx: -slot.minX, dy: -slot.minY)
        let radius = min(cornerRadius, inner.width / 2, inner.height / 2)
        let coversSlot = inner.minX <= 0 && inner.maxX >= slot.width && inner.minY <= -radius && inner.maxY >= slot.height + radius
        card = coversSlot ? nil : inner
        self.radius = radius
    }
}
