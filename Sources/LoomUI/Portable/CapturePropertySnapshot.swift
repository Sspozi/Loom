import LoomCore

struct LoomCapturePropertySnapshot<Value> {
    private let values: [(String, Value)]
    private let contents: Value?
    private let filters: [Value]?

    init(
        kind: LoomCaptureNodeKind,
        includeCornerCurve: Bool,
        readValue: (String) -> Value?,
        captureContents: () -> Value?,
        readFilters: () -> [Value]?,
        copyFilter: (Value) -> Value?
    ) {
        let keys = LoomCaptureKeyPolicy.keys(for: kind, includeCornerCurve: includeCornerCurve)
        values = keys.compactMap { key in readValue(key).map { (key, $0) } }
        contents = captureContents()
        filters = readFilters()?.map { copyFilter($0) ?? $0 }
    }

    func apply(
        writeValue: (String, Value) -> Void,
        writeContents: (Value?) -> Void,
        writeFilters: ([Value]?) -> Void
    ) {
        for (key, value) in values { writeValue(key, value) }
        writeContents(contents)
        writeFilters(filters)
    }
}
