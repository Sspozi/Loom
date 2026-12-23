import Foundation

struct ModalMorphOrigin<Image, Corners, Live> {
    struct Shape {
        let rect: CGRect
        let radius: CGFloat
        let corners: Corners
    }

    struct Control {
        let isHeld: Bool
        let landsLive: Bool
        let live: () -> Live?
        let shape: () -> Shape
    }

    struct Landing {
        let shape: Shape
        let image: Image?
        let live: Live?
    }

    private var image: Image?
    private var shape: Shape?

    mutating func opened(from shape: Shape, image: Image?, landsLive: Bool) {
        self.image = image
        self.shape = landsLive ? nil : shape
    }

    func control(usesSource: Bool, usesRegion: Bool, source: () -> Control?, region: () -> Control?) -> Control? {
        if usesSource, let control = source() { return control }
        return usesRegion ? region() : nil
    }

    func landing(on control: Control?, container: CGRect) -> Landing? {
        guard let control else {
            guard let shape, let image else { return nil }
            return Landing(shape: shape, image: image, live: nil)
        }
        guard control.landsLive else { return Landing(shape: control.shape(), image: image, live: nil) }
        guard control.isHeld, container.width >= 1, container.height >= 1, let live = control.live() else { return nil }
        return Landing(shape: control.shape(), image: nil, live: live)
    }
}
