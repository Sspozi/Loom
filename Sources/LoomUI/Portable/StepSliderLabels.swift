import Foundation

struct LoomStepSliderLabels: Equatable {
    enum Titles { case none, caption, steps }

    let titles: Titles
    let images: [String]

    init(titles count: Int, options: [LoomStepOption]) {
        titles = count == 1 ? .caption : count > 1 && count == options.count ? .steps : .none
        images = titles == .steps ? options.map(\.image) : []
    }

    var pictures: [String] { images.filter { !$0.isEmpty } }

    func frames(in geometry: LoomStepSliderGeometry, titles sizes: [CGSize], pictures: [CGSize?]) -> (titles: [CGRect], pictures: [CGRect]) {
        guard titles == .steps else { return (sizes.map { geometry.captionRect(size: $0) }, []) }
        var frames: (titles: [CGRect], pictures: [CGRect]) = ([], [])
        for (index, size) in sizes.enumerated() {
            let picture: CGSize? = images[index].isEmpty ? nil : pictures[frames.pictures.count] ?? .zero
            let placed = geometry.titleRects(index, title: size, image: picture)
            frames.titles.append(placed.title)
            if let image = placed.image { frames.pictures.append(image) }
        }
        return frames
    }
}

struct LoomStepSliderInk<Color: Equatable> {
    private struct Key: Equatable {
        let texts: [UInt64]
        let images: [String]
        let colors: [Color]
        let scale: CGFloat
    }

    private var drawn: Key?

    mutating func changes(texts: [UInt64], images: [String], colors: [Color], scale: CGFloat) -> Bool {
        let next = Key(texts: texts, images: images, colors: colors, scale: scale)
        guard next != drawn else { return false }
        drawn = next
        return true
    }
}

struct LoomStepSliderLensPose: Equatable {
    let start: CGRect
    let frame: CGRect
    let isLifted: Bool

    var progress: CGFloat { isLifted ? 1 : 0 }

    func thumbOpacity(covered: Bool) -> Float { isLifted && covered ? 0 : 1 }
}

extension LoomStepSliderState {
    func lensPose(in geometry: LoomStepSliderGeometry, from previous: CGRect?) -> LoomStepSliderLensPose {
        let rest = geometry.thumbRect(at: target)
        return LoomStepSliderLensPose(start: previous ?? rest, frame: lifted ? geometry.liftedRect(around: rest) : rest, isLifted: lifted)
    }
}
