# MacPulse sync on SpaceERP

MacPulse stores its own projects, boards, columns, tasks and attachments in
`macpulse_*` tables. SpaceERP hosts the API and database. ERP project and task
records are independent. Migration 0044 revokes legacy board links and creates
the new tables. It does not copy or delete ERP work.

## Project identity

MacPulse reads `remote.origin.url` from the first workspace folder. The key is
lowercase SHA-256 of three newline-separated values: lowercase hostname,
non-default port (or empty), and repository path with enclosing slashes and one
trailing `.git` removed. The path keeps its case. Git SCP syntax such as
`git@example.com:team/app.git` and `https://example.com/team/app` identify the
same project. Credentials are excluded. A missing or unsupported origin leaves
boards local. A renamed remote can yield a new key. Existing synced boards stay
associated with their original key.

This API intentionally has no token or organization. Anyone who knows or
guesses the remote can derive the same key and read, edit, or delete its data.
The key identifies data and does not grant confidentiality. The app uses
`https://erp.spacedev.vn` and rejects redirects.

## API

Prefix `/api/public/v1/macpulse/projects/{key}`. JSON read responses use
`{ "success": true, "data": … }`.

- `GET /boards` lists board IDs, names, instructions and deletion markers.
- `GET /events` opens a server-sent event stream for the project. It sends
  `data: ready` after subscribing and after missed events, and sends
  `data: <board UUID>` after a committed board change. The server sends
  keep-alive comments every 10 seconds. A client can set the same UUID in
  `X-MacPulse-Observer` on the stream and its writes to skip its own events.
- `POST /boards` accepts `{ board, columns }`. Creation is idempotent and
  initializes the columns in the same transaction.
- `GET /boards/{board}` returns `{ board, columns, tasks, editableColumns }`.
- `PATCH /boards/{board}` accepts `{ before, after }` for name and instructions.
  An outdated base returns 409.
- `DELETE /boards/{board}` removes the contents and leaves a deletion marker.
- `PUT /boards/{board}/tasks/{id}` accepts `baseVersion`, title, markdown,
  columnId, priority, progress, archived and optional checklist. Identical
  retries return the existing version, stale edits return 409, and updating
  a missing task with a base version returns 410.
- `DELETE /boards/{board}/tasks/{id}?baseVersion=…` deletes a task if the
  version still matches. A deleted task is already considered gone.
- `PUT|DELETE /boards/{board}/columns/{id}` changes columns. A column with tasks
  or the only column cannot be deleted. Column PUT accepts `title` and `create`.
- `PUT /boards/{board}/columns/order` and
  `PUT /boards/{board}/columns/{id}/order` accept `{ ids }`.
- `PUT|GET /boards/{board}/images/{name}` stores and returns attachment bytes.
  Names use a UUID and an image extension. Uploads are limited to 10 MB per file
  and 128 MB per board.

## Project details and members

`PUT /team` accepts `{ project, members }`, both optional, and returns the
merged result in the same shape. `project` is `{ name, repository, updatedAt }`;
a member is `{ login, name, avatarUrl, githubId, role, removed, updatedAt }`.
`updatedAt` is in milliseconds since 1970. For the project and for each login
(compared without case) the newest record wins and an equal one keeps what is
stored. Zero marks what a client filled in by itself. A removed member stays
as a marker. A project holds at most 500 members. A change sends `data: team`
on the event stream. This route is public like the others, so anyone who can
derive the project key can read the members' GitHub logins and names. No email
address is sent. A server without the route answers 404, which the client
ignores.

The client keeps the records in `.macpulse/config/project.json` and
`.macpulse/config/members/<login>.json`, which are meant to be committed.

## Client behavior

The first visit to Công việc for an open project subscribes to events and
loads the catalog once. A board event or local edit refreshes only the affected
board. Switching boards and moving the pointer do not start a refresh. The
client reloads the catalog when it reconnects or the server reports missed
events. Older servers still accept the initial sync and local edits.
The project catalog is empty until a board is created. Existing local MacPulse boards
become eligible for sync when the project has an origin. A board belonging to
the retired ERP link workflow stays local, with its old key removed. The server
does not import linked ERP boards.

Task merge compares the local card, the remote card and the last agreed
version. If both devices wrote different text or checklist content, the server
version stays on the original card and the other edit is preserved in a
conflict copy. Only an explicit local deletion schedules a server deletion.

To exercise the API from Swift, run the SpaceERP server against a throwaway
PostgreSQL database and set `MACPULSE_TEST_SYNC_URL=http://localhost:3600` for
`BoardSyncLiveTests`. For app testing, use `MACPULSE_BOARD_SERVER` with separate
`MACPULSE_PROJECTS_FILE` and `MACPULSE_STATE_FILE` values.
