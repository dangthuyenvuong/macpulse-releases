import MacPulseCore
import SwiftUI

/// Creates a board, or edits its name and the instructions an AI follows on it.
struct WorkBoardForm: View {
    /// Nil for a new board.
    let board: WorkBoard?
    let save: (_ name: String, _ instructions: String) -> Void
    let close: () -> Void

    @State private var name: String
    @State private var instructions: String
    @FocusState private var namesBoard: Bool

    init(board: WorkBoard?, save: @escaping (String, String) -> Void, close: @escaping () -> Void) {
        self.board = board
        self.save = save
        self.close = close
        _name = State(initialValue: board?.name ?? "")
        // A board from before has none yet and is offered the default; one the
        // user emptied stays empty.
        _instructions = State(initialValue: board?.instructions ?? WorkBoard.defaultInstructions)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(board == nil ? "Tạo bảng" : "Chỉnh sửa bảng").font(.headline)
            TextField("Tên bảng", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($namesBoard)
            HStack {
                Text("Hướng dẫn cho AI").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Dùng hướng dẫn mặc định") { instructions = WorkBoard.defaultInstructions }
                    .controlSize(.small)
                    .disabled(instructions == WorkBoard.defaultInstructions)
            }
            TextEditor(text: $instructions)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Hướng dẫn cho AI")
            Text("AI đọc phần này khi làm công việc trong bảng.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
            HStack {
                Spacer()
                Button("Hủy", action: close).keyboardShortcut(.cancelAction)
                Button("Lưu") {
                    save(trimmedName, instructions.trimmingCharacters(in: .whitespacesAndNewlines))
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 440)
        .onAppear { namesBoard = true }
    }
}
