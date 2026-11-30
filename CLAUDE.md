# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Brownfield Todo app from an AI-assisted SDLC capstone (EPAM QE with AI). Python 3.11, SQLite persistence, FastAPI HTTP layer. `docs/` holds requirements, architecture, impl-plan and design-review (the planning artifacts the code was derived from); `docs/architecture.md` has the intended component/data-flow design.

## Commands

Use the repo's `.venv` (Windows: `.venv\Scripts\activate`). `pyproject.toml` declares pytest, pytest-html (used by `build.py`), fastapi, uvicorn and httpx (for `TestClient`).

```bash
python -m pytest tests/ -q                      # full Python suite (~112 tests, ~5s)
python -m pytest tests/test_service.py::test_name   # single test
python -m pytest tests/ -k "search"             # by keyword
python build.py                                 # init schema -> pytest + HTML report (artifacts/report.html) -> zip bundle
python -m uvicorn server:app --port 8000        # run the API
pwsh ci/two_phase_persistence_test.ps1          # start server, create task, restart, verify persisted
cd tests && npm install && npx playwright test  # Playwright API specs (tests/todo_enhancements.api.spec.ts), needs server on BASE_URL (default localhost:8000)
```

No linter is configured. `tests/conftest.py` only puts the repo root on `sys.path`, so run pytest from the repo root.

## Architecture

Strict three-layer stack under `src/`, with `server.py` as a thin HTTP adapter:

`server.py` (FastAPI, Pydantic request models) -> `service.TaskService` (validation, domain errors) -> `repository.TaskRepository` (SQL) -> `database.Database` (connections, schema).

- **Error translation is layered.** `service` raises `ValidationError` / `NotFoundError`; `repository` raises `RepositoryError` (wrapping `sqlite3.Error` / `DatabaseError`); `database.session()` converts all `sqlite3` errors to `DatabaseError`. `server.py` maps `ValidationError`->400, `NotFoundError`->404. A `RepositoryError` from invalid input that slips past service validation is NOT caught on create/update and will 500.
- **Validation is duplicated on purpose.** The service normalizes (strips title/description, checks ISO `YYYY-MM-DD` due dates); the repository re-checks status/priority/title length; the DB has `CHECK` constraints (status in `pending|done`, priority 0-5, non-blank title). Keep all three consistent when changing task rules.
- **Connection per operation.** `Database.session()` opens a fresh connection (autocommit mode, `isolation_level=None`, WAL) and closes it on exit; repository methods issue explicit `BEGIN`/`COMMIT`. `:memory:` DBs therefore don't persist between calls, so tests use file DBs (pytest `tmp_path`).
- **Update semantics:** `TaskUpdate` uses `None` = "unchanged"; to null a due date you must pass `clear_due_date=True`.
- **Search quirk:** `list_tasks` filters/sorts/paginates in SQL, but the keyword `q` is applied in Python (casefolded substring on `title` only) *after* `LIMIT/OFFSET`, so paged keyword searches can return short pages. The service's `limit`/`offset` validation allows 0 but the repository rejects `limit < 1` or `> 1000`.
- **DB path:** `server.py` hardcodes `todo.db` at import time (and calls `init_schema()`); `database.DEFAULT_DB_PATH` honors `TODO_DB_PATH` but the server does not use it. `tests/test_api_todo.py` imports `server.app`, so API tests touch the real `todo.db` in the repo root.

## Gotchas

- `server.py` exposes `POST /tasks`, `GET /tasks` (only `q` and `status` params), `GET/PUT/DELETE /tasks/{id}`. The service's other search filters (priority, due dates, sort, paging) are not exposed over HTTP.
- `todo.db`, `.venv/`, and `__pycache__/` are git-ignored. `artifacts/report.html`, `task_id.txt` and the bundle zip are still tracked.
