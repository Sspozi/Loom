#if LOOM_CAPTURE
import CLoomHost
import Foundation
import LoomBenchScenes

final class BenchPictures {
    struct Bitmap {
        let side: Int
        private(set) var pixels: [UInt8]

        init(side: Int, pixels: [UInt8]) { (self.side, self.pixels) = (side, pixels) }

        init(side: Int, _ red: Double = 0, _ green: Double = 0, _ blue: Double = 0, alpha: Double = 0) {
            self.side = side
            pixels = Array([red, green, blue, alpha].map { UInt8(($0 * 255).rounded()) }.map { [$0] }.joined())
            pixels = (0..<side * side).flatMap { [pixels] _ in pixels }
        }

        mutating func ellipse(_ x: Double, _ y: Double, _ width: Double, _ height: Double, turned angle: Double = 0, _ color: [Double], _ alpha: Double) {
            let reach = max(width, height) / 2, cosine = cos(angle), sine = sin(angle), ink = color.map { $0 * 255 * alpha } + [255 * alpha]
            let rows = max(0, Int(y - reach))..<max(max(0, Int(y - reach)), min(side, Int(y + reach) + 1))
            let columns = max(0, Int(x - reach))..<max(max(0, Int(x - reach)), min(side, Int(x + reach) + 1))
            for row in rows {
                for column in columns {
                    let dx = Double(column) + 0.5 - x, dy = Double(row) + 0.5 - y
                    let u = (dx * cosine + dy * sine) / (width / 2), v = (dy * cosine - dx * sine) / (height / 2)
                    guard u * u + v * v <= 1 else { continue }
                    let at = (row * side + column) * 4
                    for channel in 0..<4 { pixels[at + channel] = UInt8(min(255, ink[channel] + Double(pixels[at + channel]) * (1 - alpha))) }
                }
            }
        }

        func resized(to target: Int) -> Bitmap {
            guard target != side else { return self }
            var made = Bitmap(side: target)
            let step = Double(side) / Double(target)
            let places = (0..<target).map { index -> (Int, Int, Int) in
                let at = max(0, min(Double(side - 1), (Double(index) + 0.5) * step - 0.5)), low = Int(at)
                return (low * 4, min(side - 1, low + 1) * 4, Int((at - Double(low)) * 256))
            }
            for row in 0..<target {
                let (top, bottom, down) = places[row]
                for column in 0..<target {
                    let (left, right, across) = places[column], at = (row * target + column) * 4
                    for channel in 0..<4 {
                        func value(_ line: Int) -> Int { Int(pixels[line * side + left + channel]) * (256 - across) + Int(pixels[line * side + right + channel]) * across }
                        made.pixels[at + channel] = UInt8((value(top) * (256 - down) + value(bottom) * down) >> 16)
                    }
                }
            }
            return made
        }
    }

    struct Film {
        private let side: Int
        private let pixels: Data

        init(_ count: Int, side: Int, _ make: (Int) -> Bitmap) throws {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("loom-bench-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            for index in 0..<count { try handle.write(contentsOf: make(index).pixels) }
            try handle.close()
            self.side = side
            pixels = try Data(contentsOf: file, options: .alwaysMapped)
        }

        subscript(_ index: Int) -> Bitmap {
            let size = side * side * 4, start = pixels.startIndex + index * size
            return Bitmap(side: side, pixels: Array(pixels[start..<start + size]))
        }
    }

    static let photos = 48, stickers = 12, frames = 60
    private static let limit = 1024
    private let queue = DispatchQueue(label: "loom.bench.pictures", qos: .userInitiated)
    private let originals: Film
    private let film: Film
    private var moving: [Int: (id: UInt32, shown: Int)] = [:]
    private var ready: [String: UInt32] = [:]
    private var frame = 0
    private var scale = 1.0

    init() throws {
        originals = try Film(Self.photos, side: 512, Self.photo)
        film = try Film(Self.stickers * Self.frames, side: 152) { Self.sticker($0 / Self.frames, $0 % Self.frames) }
    }

    func show(frame: Int, scale: Double) { (self.frame, self.scale) = (frame, scale) }

    func picture(_ name: String, _ size: CGSize) -> HostPicture? {
        let parts = name.split(separator: ":")
        guard parts.count == 2, let number = Int(parts[1]) else { return nil }
        switch parts[0] {
        case "photo": return HostPicture(id: photo(number, width: max(1, min(Self.limit, Int(max(size.width, size.height) * scale)))))
        case "sticker", "emoji": return HostPicture(id: sticker(number), next: 1.0 / 60)
        default: return nil
        }
    }

    private func sticker(_ number: Int) -> UInt32 {
        let key = number % (Self.stickers * Self.frames), index = number % Self.stickers * Self.frames + (frame + number) % Self.frames
        if let known = moving[key], known.shown == index { return known.id }
        let id = Self.show(film[index], as: moving[key]?.id ?? loom_image_create())
        moving[key] = (id, index)
        return id
    }

    private func photo(_ number: Int, width: Int) -> UInt32 {
        let key = "\(number):\(width)"
        if let id = ready[key] { return id }
        let id = loom_image_create(), originals = originals
        ready[key] = id
        queue.async {
            let made = originals[number % Self.photos].resized(to: width)
            DispatchQueue.main.async {
                _ = Self.show(made, as: id)
                loom_host_redraw()
            }
        }
        return id
    }

    private static func show(_ bitmap: Bitmap, as id: UInt32) -> UInt32 {
        _ = loom_image_show(id, UInt32(bitmap.side), UInt32(bitmap.side), bitmap.pixels, bitmap.pixels.count)
        return id
    }

    static func photo(_ seed: Int) -> Bitmap {
        var random = SeededRandom(UInt64(seed) + 77), made = Bitmap(side: 512, 0.8, 0.85, 0.9, alpha: 1)
        for _ in 0..<60 {
            let color = [random.unit(), random.unit(), random.unit()], side = 40 + random.unit() * 240
            made.ellipse(random.unit() * 512, 512 - random.unit() * 512, side, side, color, 0.5)
        }
        return made
    }

    static func sticker(_ set: Int, _ frame: Int) -> Bitmap {
        var made = Bitmap(side: 152)
        let angle = Double(frame) / Double(frames) * 2 * .pi, turn = -sin(angle) * 0.4, hue = Double(set) / Double(stickers) * 6
        let color = [0.0, 4, 2].map { offset -> Double in
            let k = (hue + offset).truncatingRemainder(dividingBy: 6)
            return 0.95 * (1 - 0.7 * (1 - max(0, min(1, abs(k - 3) - 1))))
        }
        func part(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: [Double]) {
            made.ellipse(76 + x * cos(turn) + y * sin(turn), 76 + x * sin(turn) - y * cos(turn), width, height, turned: turn, color, 1)
        }
        part(0, -6 + abs(sin(angle * 2)) * 14, 116, 104, color)
        part(-23, 13, 14, 18, [0.1, 0.1, 0.1])
        part(23, 13, 14, 18, [0.1, 0.1, 0.1])
        return made
    }
}
#endif
