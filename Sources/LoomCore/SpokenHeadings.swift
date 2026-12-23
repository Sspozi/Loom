import Foundation

public enum LoomSpokenHeadings {
    public static func find(for controls: [Int], isText: (Int) -> Bool, label: (Int) -> String, text: (Int) -> String?) -> [(control: Int, heading: String)] {
        guard controls.count > 1 else { return [] }
        let candidates = controls.indices.filter { controls[$0] > 0 && isText(controls[$0] - 1) }
        guard !candidates.isEmpty else { return [] }
        let labels = controls.map(label)
        var uses: [String: Int] = [:]
        for label in labels where !label.isEmpty { uses[label, default: 0] += 1 }
        return candidates.compactMap { index in
            guard uses[labels[index], default: 0] > 1, let title = text(controls[index] - 1), !title.isEmpty else { return nil }
            return (controls[index], title == title.uppercased() ? title.localizedCapitalized : title)
        }
    }
}
