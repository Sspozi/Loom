import LoomCore

extension LoomSearchEditorEvent {
    func answer(_ model: LoomSearchFieldModel, responder: Bool, policy: LoomRuntime?) -> LoomSearchEditorAction? {
        guard let policy else { return ownAnswer(model, responder: responder) }
        return route(to: policy, model: model, responder: responder)
    }

    private func ownAnswer(_ model: LoomSearchFieldModel, responder: Bool) -> LoomSearchEditorAction? {
        let focused = model.state == .focus
        switch self {
        case .pointer:
            if !focused { return .change(.focus, animated: true) }
            return responder ? nil : .refocus
        case .became:
            return focused ? nil : .change(.focus, animated: true)
        case .editingBegan, .accessibility:
            return .change(.focus, animated: true)
        case .resigned:
            return focused && model.isEmpty ? .change(.none, animated: true) : nil
        case .editingEnded:
            return model.isEmpty ? .change(.none, animated: true) : nil
        case .windowDetached:
            return model.isEmpty ? .change(.none, animated: false) : nil
        case .cancel:
            switch model.cancellation {
            case .clear: return .clear
            case .close: return .change(.none, animated: true)
            }
        }
    }
}
