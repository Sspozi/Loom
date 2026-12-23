import Foundation
import LoomGeometry

public enum LoomHostedLayersPlan {
    enum SourceChange: Equatable { case none, keepsPlayer, replaces }

    static func sourceChange(from old: String?, to new: String, isPlayback: Bool) -> SourceChange {
        guard old != new else { return .none }
        guard isPlayback, let previous = old.flatMap(LoomMediaSource.init), let next = LoomMediaSource(new),
              previous.identity == next.identity else { return .replaces }
        return .keepsPlayer
    }

    public static func shouldApplySampling(_ sampling: String?) -> Bool {
        guard let sampling else { return false }
        return !sampling.isEmpty
    }
}
