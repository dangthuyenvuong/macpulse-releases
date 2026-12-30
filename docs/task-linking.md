# Thiết kế: gắn Task với chat AI, nhánh và commit

Trạng thái: đợt 1 đến 3 (mục 11) đã có code. Đợt 3 khác bản thiết kế ở chỗ: nhánh và đường dẫn worktree chỉ lưu trên máy (`task-links`, không có trường `work`), có nút merge (mục 5a), chưa có "Xem thay đổi" (xem ở tab của worktree) và ô Task chưa tự chọn theo nhánh. Chưa làm trong đợt 1: nhãn task ở danh sách chat, nhớ app AI chọn gần nhất.

## 1. Mục tiêu

Mở một task là biết: AI nào đang làm, làm ở nhánh nào, đã commit gì, đang chờ gì.
Đứng ở chat hay commit cũng quay lại được task.

Ngoài phạm vi đợt này: PR, CI, deploy, thông báo macOS.

## 2. Luồng chính

1. Trên task, bấm **Giao cho AI** và chọn (chưa mở gì; lựa chọn lưu trong `task-links`,
   còn đổi được đến khi bấm **Thực thi**, là lúc bước 2 và 3 chạy. Model và effort không
   chọn ở MacPulse vì liên kết mở chat không nhận, người dùng tự chọn trong app AI):
   - Claude Code hoặc ChatGPT.
   - Nơi làm: **nhánh hiện tại** (mặc định) hoặc **worktree riêng**.
   - Repo, chỉ hỏi khi workspace có nhiều repo.
2. MacPulse tạo nhánh và worktree nếu được chọn.
3. MacPulse mở chat mới trong app AI, điền sẵn nội dung task. **Người dùng tự bấm gửi.**
4. Khi phiên chat xuất hiện trong dữ liệu của app đó, MacPulse tự gắn nó vào task.
5. AI làm xong, chuyển task sang "Kiểm tra lại" theo `.macpulse/AGENTS.md`.
6. Người dùng xem diff và commit ngay từ task.

## 3. Mở chat

| App | Liên kết | Ghi chú |
|---|---|---|
| Claude | `claude://code/new?folder=…&q=…` | `q` bị cắt ở khoảng 14.000 ký tự. |
| ChatGPT | `codex://threads/new?path=…&prompt=…` | |

Hai tham số này đọc được từ mã của Claude 20.3155.1 và ChatGPT 26.1218.51550. Chúng không
được cam kết. Đã mở thử với ChatGPT: điền đúng nội dung và thư mục. Claude chưa được
kiểm tra bằng mắt. Chưa có phương án dự phòng khi app không điền nội dung.

Prompt giữ ngắn, không nhét cả mô tả task vào:

```
Làm task "<tiêu đề>".
Đọc file: <đường dẫn tuyệt đối tới tasks/<id>.json>
Quy tắc: <đường dẫn tuyệt đối tới .macpulse/AGENTS.md>
Khi commit, thêm dòng: MacPulse-Task: <id>
[macpulse-task:<id>]
```

- Đường dẫn tuyệt đối là bắt buộc: trong worktree, `.macpulse` là một bản sao khác (hoặc
  không có), AI sẽ sửa nhầm file mà app không thấy.
- Dòng đầu không được bắt đầu bằng `/`.
- Tiêu đề task có thể đến từ server đồng bộ hoặc repo của người khác, nên cắt còn một
  dòng. Vì người dùng phải bấm gửi, họ luôn thấy prompt trước khi chạy.

### Chạy nền (chỉ Claude, mặc định)

"Thực thi" chạy `claude --bg` với cùng nội dung trên, kèm model, effort và chế độ quyền đã chọn.
Chat được gắn ngay theo id phiên, không chờ người dùng gửi. Phiên nền bật Remote Control, nên
đang làm hoặc đang chờ thì "Mở" hiện trực tiếp trong app Claude mà không dừng. Phiên đã xong
thì MacPulse dừng nó rồi mở như chat thường (app không resume chat mà phiên nền còn giữ). CLI chưa đăng nhập thì task hiện lệnh
`claude auth login` và nút chạy. Thư mục chưa được tin cậy thì người dùng tự đồng ý trong
terminal.

## 4. Nhận ra phiên chat

`ClaudeCatalog` và `CodexCatalog` đã đọc tin nhắn đầu của mỗi phiên. Thêm việc tìm
`[macpulse-task:<UUID>]` trong tin nhắn đó.

- Chính xác hơn đoán theo thư mục và thời gian, kể cả khi giao nhiều task cùng lúc.
- Chạy cả khi MacPulse đã đóng lúc người dùng bấm gửi.
- Một task có thể có nhiều phiên.
- Người dùng xóa dòng đánh dấu thì không tự gắn được. Khi đó dùng **Gắn chat có sẵn** (chọn
  từ danh sách chat của dự án). Cũng có **Gỡ**.

**Tạo task từ chat** (chiều ngược lại): chat chưa gắn task có nút **+ Task**, đúng chỗ của nút **Task**.
MacPulse tạo thẻ tên theo chat, nội dung là tin nhắn đầu tiên, ở bảng đang chọn, cột "Đang làm", gắn
chat vào thẻ rồi mở thẻ. Trước khi tạo có hộp thoại hỏi (sửa được tên), bấm Hủy thì không tạo gì. Xóa task trong app thì chat
được gỡ liên kết và lại có nút **+ Task**. Không gửi gì vào chat.

## 5. Nhánh và worktree

| | Nhánh hiện tại | Worktree riêng |
|---|---|---|
| Khi nào | Sửa nhỏ, chạy một AI | Chạy nhiều AI song song |
| Nhánh | không tạo | `task/<tiêu-đề-không-dấu>-<4 ký tự id>` |
| Thư mục | repo | `<repo>/.claude/worktrees/<tên>` |
| Commit thuộc task | chỉ theo trailer | theo trailer và theo nhánh |

- Đặt worktree dưới `.claude/worktrees/` vì `ClaudeCatalog.projectPath` đã gộp đường dẫn
  này về dự án gốc. `CodexCatalog` gộp mọi worktree qua file `.git`.
- MacPulse thêm thư mục đó vào `.git/info/exclude`, không sửa `.gitignore` của repo.
- Không tự xóa worktree. Nút **Dọn worktree** chỉ bật khi không còn thay đổi chưa commit và
  nhánh đã merge, và vẫn hỏi lại.
- Worktree mới không có file bị ignore (`.env`, `node_modules`). Hộp thoại phải nói rõ.

## 5a. Kiểm tra và merge

AI chỉ commit trong worktree, không push, không merge. Người dùng bấm **Mở để test**
(worktree mở thành một tab dự án), test xong thì bấm **Merge**:

1. Dừng nếu worktree còn file chưa commit.
2. Fetch, đưa nhánh gốc lên bằng remote.
3. Hỏi trước bằng `git merge-tree`. Có xung đột thì dừng, báo danh sách file, không đổi gì.
4. `merge --no-ff`, push nhánh gốc, chuyển task sang cột hoàn thành.

## 6. Commit

Nguồn sự thật là trailer `MacPulse-Task: <id>` trong commit message:

- Một commit cho nhiều task thì có mỗi task một dòng.
- Đi theo git sang máy khác, còn lại sau khi rebase hoặc cherry-pick.
- Không cần lưu hash vào file task, nên không lệch và không gây xung đột.
- Tra bằng `git log --all --grep "MacPulse-Task: <id>"`, giới hạn số kết quả.

Ai thêm trailer:

- AI: theo prompt và `.macpulse/AGENTS.md`.
- Người dùng commit trong Source Control: ô "Task" cạnh ô message, tự chọn sẵn khi đang ở
  nhánh `task/…`.

Task ở worktree còn hiện thêm các commit `git log <gốc>..<nhánh>` thiếu trailer. Task làm
trên nhánh hiện tại mà AI quên trailer thì commit đó không được tính. MacPulse không đoán.

## 7. Dữ liệu

Tách theo việc dữ liệu có ý nghĩa trên máy khác hay không.

**Trong file task** (đi theo git), một trường tùy chọn:

```json
"work": { "branch": "task/them-dang-nhap-bc0e", "base": "main", "repo": "" }
```

`repo` là đường dẫn tương đối trong workspace.

**Cạnh danh sách dự án** (chỉ trên máy này), `task-links/<project id>.json`:

```json
{ "<task id>": { "chats": [{ "app": "claude", "id": "<uuid>", "added": 0 }],
                 "worktree": "/…/.claude/worktrees/…" } }
```

Phiên chat và đường dẫn tuyệt đối là của riêng máy này, không đưa vào repo.

**Đồng bộ space-erp**: `SyncFields` không có `work`. Đợt này giữ `work` ở máy, không gửi
lên server. Cần test rằng đồng bộ và `WorkCard.merging` không làm mất trường này.

Mọi giá trị đọc từ file task là không tin được: tên nhánh qua `checkName`, `repo` không
được thoát ra ngoài dự án.

## 8. Giao diện

**Cửa sổ task**, thêm một khối "Công việc AI":

```
 AI        ● Claude · Thêm đăng nhập        Đang làm        [Mở]
           ○ ChatGPT · Review đăng nhập     Đã xong         [Mở]
           [Giao cho AI]  [Gắn chat có sẵn]
 Nhánh     task/them-dang-nhap-bc0e  ↑2     [Xem thay đổi]  [⋯]
 Commit    a1b2c3  Thêm form đăng nhập      2 giờ trước
```

**Thẻ Kanban**: một dấu trạng thái, dùng lại ký hiệu của chat (sao động = đang làm,
"?" vàng = chờ trả lời, chấm = chưa đọc), và số commit.

**Danh sách chat**: chat đã gắn có nhãn task, bấm vào mở task.

**Source Control**: commit có trailer hiện nhãn task, bấm vào mở task.

Nhãn mới dùng tiếng Việt, theo màn hình Dự án.

## 9. Tự chuyển cột

| Sự kiện | Hành động |
|---|---|
| Phiên chat được gắn (người dùng đã bấm gửi) | "Cần làm" → "Đang làm" |
| AI chờ trả lời | chỉ đánh dấu |
| Lượt của AI kết thúc | không chuyển. AI tự chuyển sang "Kiểm tra lại" theo quy tắc |
| Người dùng duyệt | người dùng tự kéo sang "Hoàn thành" |\n| Commit trong Source Control có chọn task | task → cột "Hoàn thành", các chat đã gắn được đánh dấu xong (chat chạy tiếp thì tự mở lại) |

Một lượt kết thúc không có nghĩa là xong việc, nên app không suy ra từ đó.

`.macpulse/AGENTS.md` chỉ được ghi một lần và không bị ghi đè, nên dự án cũ không tự có quy
tắc trailer. Vì vậy prompt nhắc trực tiếp.

## 10. Vị trí trong code

| Việc | Nơi |
|---|---|
| Prompt, tên nhánh, đọc dòng đánh dấu (thuần, có test) | `MacPulseCore/Projects/TaskWork.swift` mới |
| Liên kết cục bộ | `MacPulseCore/Projects/TaskLinkStore.swift` mới |
| `newChatURL` nhận thêm prompt | `ChatApps.swift` |
| Tìm dòng đánh dấu | `ClaudeSessions.swift`, `CodexSessions.swift` |
| Worktree, log theo trailer | `MacPulseCore/Git/GitRepository.swift` |
| Trường `work` | `WorkBoards.swift` |
| Khối trong cửa sổ task | `WorkCardEditor.swift` |
| Dấu trên thẻ | `WorkBoardView.swift` |

## 11. Thứ tự làm

1. **Giao và gắn chat.** Prompt điền sẵn, dòng đánh dấu, khối AI trong task, dấu trên thẻ.
   Chưa đụng git. Đã dùng được ngay.
2. **Commit.** Trailer, danh sách commit trong task, ô Task ở Source Control.
3. **Worktree.** Tạo, xem thay đổi, dọn. Làm sau cùng vì rủi ro nhất.

## 12. Cần kiểm chứng trước khi code

- Mở thử hai liên kết: nội dung có được điền, chat có mở đúng thư mục không.
- Với `folder` là worktree, Claude có mở đúng worktree đó hay tự tạo worktree khác.
- Tin nhắn đầu có xuất hiện đủ sớm trong transcript và trong `state_*.sqlite` không.
  `CodexCatalog` chỉ đọc 400 ký tự của `preview`, nên có thể phải đọc transcript.
