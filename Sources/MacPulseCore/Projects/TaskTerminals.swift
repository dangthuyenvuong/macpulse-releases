extension AppState.Terminals {
    /// Task terminals are not recreated once their shell is gone, such as after
    /// a restart of the computer: their command is not rerun. Only they have a
    /// title. While the terminal host runs them they are simply shown again.
    public func withoutTasks() -> Self {
        let active = activeIndex.flatMap { sessions.indices.contains($0) ? sessions[$0] : nil }
        let kept = sessions.filter { $0.title == nil }
        return Self(
            sessions: kept,
            activeIndex: active.flatMap(kept.firstIndex),
            isVisible: isVisible && !kept.isEmpty,
            nextNumber: nextNumber
        )
    }
}
