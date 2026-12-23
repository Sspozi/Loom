import Foundation
import LoomCore

final class ElementText {
    private static let widthsKept = 3
    private let stamp: UInt32
    private let generation: Int
    let content: Typesetter.Content
    private var blocks: [(width: CGFloat, block: TextBlock)] = []
    var measured: TextBlock?

    init(_ e: Element, _ content: Typesetter.Content, generation: Int) {
        stamp = e.styleStamp
        self.generation = generation
        self.content = content
        measured = Self.measured(e)
    }

    static func measured(_ e: Element) -> TextBlock? { (e.textLayout as? ElementText)?.measured ?? e.textLayout as? TextBlock }

    func serves(_ e: Element, generation: Int) -> Bool { stamp == e.styleStamp && self.generation == generation }

    func block(width: CGFloat, make: () -> TextBlock) -> TextBlock {
        if let known = blocks.first(where: { $0.width == width }) { return known.block }
        let made = make()
        if blocks.count == Self.widthsKept { blocks.removeFirst() }
        blocks.append((width, made))
        return made
    }
}
