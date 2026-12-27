# Board sync with space-erp

The contract between MacPulse (`MacPulseCore/Sync`) and space-erp
(`backend/crates/public-api`, module `sync`). Change the two together.

## Link code and key

- A signed-in member who may manage tasks creates a code for one board:
  `POST /api/v1/organizations/{org}/tasks/boards/{boardId}/sync-codes`
  → `{ code, expiresAt }`. The code is single use, expires after 10 minutes,
  has at least 60 bits of randomness and is stored hashed.
- `GET …/boards/{boardId}/sync-links` → `[{ id, name, createdAt, lastUsedAt }]`;
  `DELETE …/boards/{boardId}/sync-links/{id}` revokes (204).
- `POST /api/public/v1/sync/exchange` `{ code, name }` (no auth, rate limited;
  `name` is the computer's name) → `201 { key, boardId, boardName }`.
  A wrong, used or expired code is `404`.
- The key starts with `erp_sync_`, is stored hashed, and opens only the routes
  below, for its one board. It stops working when revoked or when the member who
  made the code can no longer manage tasks (`401`).
- `DELETE /api/public/v1/sync/link` revokes the key that calls it (204).

All routes below are under `/api/public/v1/sync`, authenticated with
`Authorization: Bearer erp_sync_…`, limited to 600 requests a minute per key,
and use the usual `{ "success": true, "data": … }` envelope.

## Snapshot

`GET /board` →

```json
{
  "board": { "id": "…", "name": "…" },
  "columns": [ { "id": "…", "title": "…", "autoComplete": false } ],
  "tasks": [ {
    "id": "…", "title": "…", "markdown": "…", "columnId": "…",
    "priority": "low|normal|high|urgent", "progress": 0,
    "archived": false, "version": "…"
  } ]
}
```

Columns in display order, tasks in column order (`sort_order`, then creation).
Archived tasks are included with `archived: true`; templates are not. Ids are
opaque strings (UUIDs, or 24-hex ids from old data).

`version` is a digest of title, markdown, columnId, priority, progress and
archived. Reordering does not change it.

## Writes

No write notifies anybody. Each one publishes the usual `/realtime` events so
open web pages update.

- `PUT /tasks/{id}` with
  `{ baseVersion, title, markdown, columnId, priority, progress, archived }`
  (full state) → `200` task.
  - The task does not exist and `baseVersion` is null: created with this id (a
    UUID chosen by the client). An id used outside this board is `409`.
  - The task does not exist and `baseVersion` is set: `410`.
  - The requested state already is the current one: `200`, whatever
    `baseVersion` says (retries are safe).
  - Otherwise `baseVersion` must equal the current `version`, else `409`.
  - Entering a column with `autoComplete` completes the task, as in the app.
  - `title` at most 200 characters, `markdown` at most 100 000: else `422`.
- `DELETE /tasks/{id}?baseVersion=` → `204`, also when already gone; `409` when
  `baseVersion` is not the current `version`.
- `PUT /columns/{columnId}/order` `{ ids }` → `204`. Ids not in the column are
  ignored.

## Markdown

space-erp keeps the Markdown a sync client wrote and derives the block content
the web editor shows from it. A write whose `markdown` equals the current one
leaves the content untouched. An edit of the content anywhere else drops the
stored Markdown, which is then derived from the blocks. Checklist items are
`- [ ]` / `- [x]` lines (the task's `todos` follow them).

## Pictures

In `markdown` a picture is `![alt](images/<uuid>.<ext>)`, on both sides;
`<ext>` is one of png, jpg, jpeg, gif, webp, heic.

- `PUT /images/{name}` — the raw bytes, at most 10 MB → `204`. Uploading the
  same name again is `204` and changes nothing.
- `GET /images/{name}` → the bytes; `404` for a name this board does not have.

A picture added on the web is given a name of the same form when the snapshot is
built, and is served by the same route. A client never fetches another URL.

## Live changes

`GET /events` is a `text/event-stream`. It sends `event: changed` (data `{}`)
when a task or column of the board may have changed, and a comment line every 25
seconds. It carries no content: the client reads the snapshot again, and also
does so on every reconnect. The stream ends when the key stops working.
