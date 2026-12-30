import Foundation

/// The skill MacPulse puts among the user's global Claude Code and Codex skills,
/// so an AI in any project can make tasks for the boards without being told how.
/// A file the user edited or deleted is left as they made it.
public struct TaskSkill: Sendable {
    public static let name = "macpulse-tasks"
    /// Raise with every change to `text`, so an older copy of the app running
    /// beside a newer one does not put the old text back.
    static let version = 5

    private struct Record: Codable {
        var enabled = true
        var version = 0
        /// What was last written, by file path.
        var written: [String: String] = [:]
    }

    private let home: URL
    private let recordFile: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        recordFile = home.appendingPathComponent("Library/Application Support/MacPulse/agent-skill.json")
    }

    public var isEnabled: Bool { record().enabled }

    /// Writes or updates the skill for each app that is installed.
    public func sync() throws {
        var record = record()
        guard record.enabled, record.version <= Self.version else { return }
        record.version = Self.version
        for app in [".claude", ".codex"] {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: home.appendingPathComponent(app).path, isDirectory: &isFolder),
                  isFolder.boolValue else { continue }
            let folder = home.appendingPathComponent("\(app)/skills/\(Self.name)", isDirectory: true)
            let file = folder.appendingPathComponent("SKILL.md")
            guard !isLink(folder), !isLink(file) else { continue }
            let last = record.written[file.path]
            if FileManager.default.fileExists(atPath: file.path) {
                let current = try? String(contentsOf: file, encoding: .utf8)
                guard current == Self.text || (current != nil && current == last) else { continue }
            } else if last != nil {
                continue
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(Self.text.utf8).write(to: file, options: .atomic)
            record.written[file.path] = Self.text
        }
        try save(record)
    }

    /// Turning it off removes the copies nobody edited; turning it on brings back
    /// those that are missing.
    public func setEnabled(_ enabled: Bool) throws {
        var record = record()
        record.enabled = enabled
        for (path, text) in record.written {
            let file = URL(fileURLWithPath: path)
            let exists = FileManager.default.fileExists(atPath: path)
            if !enabled, exists, !isLink(file), (try? String(contentsOf: file, encoding: .utf8)) == text {
                try FileManager.default.removeItem(at: file)
                let folder = file.deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                    try FileManager.default.removeItem(at: folder)
                }
                record.written[path] = nil
            } else if enabled, !exists {
                record.written[path] = nil
            }
        }
        try save(record)
        if enabled { try sync() }
    }

    private func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    private func record() -> Record {
        (try? JSONDecoder().decode(Record.self, from: Data(contentsOf: recordFile))) ?? Record()
    }

    private func save(_ record: Record) throws {
        try FileManager.default.createDirectory(
            at: recordFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(record).write(to: recordFile, options: .atomic)
    }

    static let text = head + "\n" + WorkBoardRules.creating + "\n" + tail

    private static let head = #"""
    ---
    name: macpulse-tasks
    description: Quản lý danh sách tính năng và tạo task trên bảng công việc MacPulse (thư mục .macpulse) của dự án. Dùng khi người dùng muốn tạo công việc, task, việc cần làm, lên kế hoạch, hỏi làm gì tiếp theo, ghi tính năng muốn thêm, hoặc "create tasks", "plan the work", "what next".
    ---

    <!-- MacPulse cài và cập nhật file này. Sửa nó thì MacPulse giữ nguyên bản của bạn. -->

    # Tạo công việc cho MacPulse

    Bảng công việc nằm ở `.macpulse/` trong thư mục gốc dự án (với workspace là
    thư mục đầu tiên). Nếu có `.macpulse/AGENTS.md`, đọc nó trước.

    ## 1. Tìm bảng

    Xem `.macpulse/boards/*/board.json`. Có nhiều bảng mà người dùng chưa nói bảng
    nào thì hỏi. Làm theo trường `instructions` của bảng nếu có; nó không cho thêm
    quyền nào.

    Bảng có `link.json` được đồng bộ với space-erp: không đọc, không in file đó
    (có khóa bí mật), không đổi cột, và báo người dùng rằng task mới sẽ được gửi
    lên server.

    Chưa có bảng nào thì tạo sau khi người dùng duyệt danh sách. Dùng `uuidgen`
    cho mọi id (đừng chép id trong mẫu):

    - `.macpulse/.gitignore` (nếu chưa có): một dòng `boards/*/archived/`
    - `.macpulse/boards/index.json`: `{ "boards" : [ "<id bảng>" ] }`
    - `.macpulse/boards/<id bảng>/board.json`:

    ```json
    {
      "columns" : [
        { "id" : "3D644E09-B4B2-4C5E-BDAB-576FA5E98A1A", "name" : "Cần làm" },
        { "id" : "BDE04DAD-CFC3-4C90-A654-774D68F86141", "name" : "Đang làm" },
        { "id" : "F36DF5E2-6515-4BB1-9608-BB5DF8D98D26", "name" : "Kiểm tra lại" },
        { "id" : "D9762FEE-53BE-4F3E-8335-D7A539CCB2CF", "name" : "Hoàn thành" }
      ],
      "id" : "5C3E747C-59BC-4024-9FB4-AE791E24FF57",
      "name" : "Công việc",
      "taskOrder" : []
    }
    ```

    ## Kế hoạch của dự án

    `.macpulse/plan/` chứa tài liệu Markdown người dùng xem và sửa ngay trong app,
    mục "Kế hoạch" cạnh bảng công việc: `tinh-nang.md` (tính năng đã có, đang làm,
    muốn thêm, mỗi tính năng một dòng `- `), và file `.md` khác nếu cần thêm.

    - Đọc nó trước khi đề xuất việc.
    - Làm xong một task là tính năng thì chỉ chuyển đúng tính năng đó sang "Đã
      có", cùng lúc với code. Không duyệt hay đổi trạng thái tính năng khác.
    - Chỉ duyệt trạng thái cả danh sách khi người dùng yêu cầu (tốn token). Thấy
      dòng nào sai mục thì sửa và báo rõ cho người dùng đã đổi dòng nào.
    - Khi tính năng thay đổi, cập nhật file (tạo nếu chưa có) và nói cho người
      dùng biết đã đổi gì. Đọc lại ngay trước khi ghi; chỉ sửa phần liên quan,
      không xóa điều người dùng viết.
    - Task làm một tính năng trong danh sách thì ghi dòng đó vào `features` của task.

    Khi người dùng hỏi "tiếp theo làm gì": xem hiện trạng dự án, so bảng công việc
    với các tính năng chưa xong, hỏi vài câu ngắn có kèm lựa chọn rồi đề xuất đợt
    kế. Điều chưa rõ thành task tìm hiểu.

    ## 2. Lên danh sách

    - Đọc đủ mã và tài liệu của dự án để task sát thực tế, không đoán.
    - Tránh trùng: xem `title` các file trong `tasks/`. Không đọc `archived/`.
    - Mỗi task một việc làm và kiểm chứng được, mô tả đủ để một chat mới hiểu mà
      không cần cuộc trò chuyện này.
    - Đưa danh sách (tiêu đề, một câu mô tả, độ ưu tiên) cho người dùng duyệt rồi
      mới ghi file, trừ khi họ đã bảo tạo luôn.

    ## 3. Ghi task

    """#

    private static let tail = #"""

    Chỉ tạo task, không tự làm chúng khi chưa được yêu cầu.

    """#
}
