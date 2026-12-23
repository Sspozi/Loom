import Foundation
import LoomGame
import LoomSIMD

struct P2TileLayout: Equatable {
    static let chunkTiles = 16

    var origin: CGPoint
    var scale: Float
    var tileWidth: Int
    var tileHeight: Int
    var width: Int
    var height: Int

    init(_ map: LoomTilemap, origin: CGPoint, scale: Float) {
        self.origin = origin
        self.scale = scale
        tileWidth = map.tileWidth
        tileHeight = map.tileHeight
        width = map.width
        height = map.height
    }

    var columns: Int { (width + Self.chunkTiles - 1) / Self.chunkTiles }
    var rows: Int { (height + Self.chunkTiles - 1) / Self.chunkTiles }
    var size: CGSize { span(width, height) }
    var tileSize: CGSize { span(1, 1) }
    var chunkSize: CGSize { span(Self.chunkTiles, Self.chunkTiles) }

    private func span(_ x: Int, _ y: Int) -> CGSize {
        CGSize(width: CGFloat(Float(x * tileWidth) * scale), height: CGFloat(Float(y * tileHeight) * scale))
    }

    func chunks(in visible: CGRect) -> SIMD4<Int32>? {
        let c = chunkSize
        guard c.width.isFinite, c.height.isFinite, c.width > 0, c.height > 0 else { return nil }
        let v = visible.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -c.width * 0.5, dy: -c.height * 0.5)
        guard v.minX.isFinite, v.maxX.isFinite, v.minY.isFinite, v.maxY.isFinite else { return nil }
        func first(_ edge: CGFloat, _ count: Int) -> Int32 { Int32(min(CGFloat(count), max(0, edge.rounded(.down)))) }
        func last(_ edge: CGFloat, _ count: Int) -> Int32 { Int32(max(-1, min(CGFloat(count - 1), edge.rounded(.down)))) }
        return SIMD4(first(v.minX / c.width, columns), first(v.minY / c.height, rows), last(v.maxX / c.width, columns), last(v.maxY / c.height, rows))
    }

    func chunkFrame(_ cx: Int, _ cy: Int) -> CGRect {
        let c = chunkSize
        return CGRect(x: CGFloat(cx) * c.width, y: CGFloat(cy) * c.height, width: c.width, height: c.height)
    }

    func chunk(ofTile x: Int, _ y: Int) -> Int { (y / Self.chunkTiles) * columns + x / Self.chunkTiles }

    func tile(at p: CGPoint) -> (x: Int, y: Int)? {
        let t = tileSize
        let x = (p.x - origin.x) / t.width, y = (p.y - origin.y) / t.height
        guard x >= 0, y >= 0, x < CGFloat(width), y < CGFloat(height) else { return nil }
        return (Int(x), Int(y))
    }

    func cell(at p: CGPoint) -> SIMD2<Int32>? {
        let t = tileSize
        let x = ((p.x - origin.x) / t.width).rounded(.down), y = ((p.y - origin.y) / t.height).rounded(.down)
        guard x.isFinite, y.isFinite, abs(x) < 1e6, abs(y) < 1e6 else { return nil }
        return SIMD2(Int32(x), Int32(y))
    }

    func center(of cell: SIMD2<Int32>) -> CGPoint {
        let t = tileSize
        return CGPoint(x: origin.x + (CGFloat(cell.x) + 0.5) * t.width, y: origin.y + (CGFloat(cell.y) + 0.5) * t.height)
    }
}

extension LoomTilemap {
    func layerIndex(named name: String?) -> Int? {
        if let name { return layers.firstIndex { $0.name == name } }
        return layers.firstIndex { $0.collides } ?? (layers.isEmpty ? nil : 0)
    }
}

enum P2Atlas {
    static func unitRect(_ r: (x: Int, y: Int, width: Int, height: Int), width: Int, height: Int) -> CGRect? {
        guard contains(r, width: width, height: height) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        return CGRect(x: CGFloat(r.x) / w, y: CGFloat(r.y) / h, width: CGFloat(r.width) / w, height: CGFloat(r.height) / h)
    }

    static func contains(_ r: (x: Int, y: Int, width: Int, height: Int), width: Int, height: Int) -> Bool {
        r.x >= 0 && r.y >= 0 && r.width > 0 && r.height > 0 && r.width <= width && r.height <= height && r.x <= width - r.width && r.y <= height - r.height
    }
}

extension P2World {
    func createTileBody(_ c: LoomTileColliders, layout: P2TileLayout, scale s: Float, shape: P2ShapeDef, trigger: (String) -> Int32) -> Int32 {
        guard !c.solids.isEmpty || !c.oneWays.isEmpty || !c.polygons.isEmpty || !c.triggers.isEmpty else { return -1 }
        let body = createBody(P2BodyDef(type: .static, position: V2(Float(layout.origin.x), Float(layout.origin.y)) / s))
        guard body >= 0 else { return -1 }
        let tw = Float(layout.tileWidth) * layout.scale / s, th = Float(layout.tileHeight) * layout.scale / s
        let strip = min(th * 0.25, 6 / s)
        func add(_ r: LoomTileRect, halfHeight hh: Float, _ def: P2ShapeDef) {
            let hw = Float(r.width) * tw / 2
            addShape(body, .box(halfWidth: hw, halfHeight: hh, center: V2(Float(r.x) * tw + hw, Float(r.y) * th + hh), angle: 0, radius: 0), def)
        }
        for r in c.solids { add(r, halfHeight: Float(r.height) * th / 2, shape) }
        var one = shape
        one.oneWay = true
        for r in c.oneWays { add(r, halfHeight: strip / 2, one) }
        for poly in c.polygons where poly.count >= 3 && poly.count <= 8 {
            addShape(body, .polygon(poly.map { V2($0.x * tw, $0.y * th) }, radius: 0), shape)
        }
        var sensor = shape
        sensor.sensor = true
        for t in c.triggers {
            sensor.userData = trigger(t.name)
            add(t.rect, halfHeight: Float(t.rect.height) * th / 2, sensor)
        }
        return body
    }
}
