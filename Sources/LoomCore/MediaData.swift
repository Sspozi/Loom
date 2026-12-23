import Foundation

public struct LoomMediaPayload: Equatable {
    public let kind: String
    public let data: Data
    public let revision: Int
}

public enum LoomMediaData {
    public static let didChange = Notification.Name("LoomMediaDataDidChange")
    public static let changedIDKey = "id"
    public static let dataMarker = LoomMediaSource.dataMarker

    private static var payloads: [String: LoomMediaPayload] = [:]
    private static var revision = 0

    @discardableResult
    public static func register(_ data: Data, kind: String = "lottie", id: String) -> String {
        revision += 1
        payloads[id] = LoomMediaPayload(kind: kind, data: data, revision: revision)
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [changedIDKey: id])
        return source(kind: kind, id: id)
    }

    public static func remove(id: String) {
        guard payloads.removeValue(forKey: id) != nil else { return }
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [changedIDKey: id])
    }

    public static func payload(id: String) -> LoomMediaPayload? {
        payloads[id]
    }

    public static func source(kind: String = "lottie", id: String) -> String {
        "\(kind):\(dataMarker):\(id)"
    }
}

public extension LoomMediaSource {
    var payload: LoomMediaPayload? {
        guard let id = dataID, let payload = LoomMediaData.payload(id: id), payload.kind == kind else { return nil }
        return payload
    }
}
