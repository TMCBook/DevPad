# Backend

FastAPI + SQLAlchemy API for DevPad.

```
cd backend
python -m venv .venv
.venv/Scripts/activate        # Windows; on macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload
```

Interactive API docs: http://localhost:8000/docs

Run the tests with `pytest` (from `backend/`). They use a throwaway in-memory database.

To check a real running server the way the iOS client talks to it, start it with a test secret and run the
smoke test (it signs its own HS256 tokens; use a throwaway `DATABASE_URL`):

```
JWT_SECRET=<32+ random chars> DATABASE_URL=sqlite:///./smoke.db uvicorn app.main:app
JWT_SECRET=<same secret> python scripts/smoke_test.py
```

## Configuration

| Env var | Default | |
|---|---|---|
| `DATABASE_URL` | `sqlite:///./devpad.db` | For Postgres: `pip install "psycopg[binary]"` and use `postgresql+psycopg://user:pass@host/devpad` |
| `CORS_ORIGINS` | `*` | Comma-separated list of allowed origins (set explicitly in production) |
| `JWT_JWKS_URL` | - | Identity provider's JWKS endpoint (RS256/ES256 tokens). Preferred. |
| `JWT_SECRET` | - | Shared secret for HS256 tokens. Used only if `JWT_JWKS_URL` is unset. |
| `JWT_AUDIENCE` / `JWT_ISSUER` | - | Checked when set. Set both in production. |
| `RATE_LIMIT_READ` / `RATE_LIMIT_WRITE` / `RATE_LIMIT_ANON` | `240` / `120` / `20` | Requests per minute |
| `MAX_BODY_BYTES` | `5242880` | Larger request bodies get 413 |
| `ENABLE_DOCS` | `1` | Set to `0` to hide `/docs`, `/redoc`, `/openapi.json` |
| `RUNNER_ENABLED` | `0` | Set to `1` to turn on `POST /run` (read "Code runner" below first) |
| `RUNNER_TIMEOUT_SECONDS` / `RUNNER_MAX_STEPS` / `RATE_LIMIT_RUN` | `5` / `1000` / `30` | Per run, and runs per minute per user |
| `RECOGNIZER_URL` | - | Address of `ml/serve.py`, e.g. `http://127.0.0.1:8800`. Unset: `.../recognize` answers 503 |
| `RATE_LIMIT_RECOGNIZE` | `20` | Recognitions per minute per user |

If neither `JWT_JWKS_URL` nor `JWT_SECRET` is set, every data route answers 503 (it never runs open). If
`JWT_JWKS_URL` is set, `JWT_ISSUER` and `JWT_AUDIENCE` must be set too, or the server refuses to start.

## Code runner

`POST /run` with `{"code": "...", "history": ["...", ...], "language": "python"}` runs the code and returns a
step-by-step trace for the visualizer: every line, call and return, with each frame's variables, the objects they
point to, and the printed output so far. `POST .../cells/{cell_id}/run` does the same for a saved Python code cell.

Blocks on a page share variables, like a Jupyter notebook. The server keeps nothing between requests, so `history`
carries the code of the blocks run before this one (oldest first); it runs first, unrecorded, so this code sees its
variables. For a saved cell, the Python code cells above it on the page are used. (The iPad app is meant to run code
on the device, keeping the variables there; the server is the fallback.) Errors in the user's code
(including syntax errors, infinite loops and timeouts) come back in a normal 200 answer, in the trace's `error`
field. The trace format is described at the top of `app/runner/tracer.py`.

Each run is a separate Python process with a time limit, a step limit (1,000), a memory limit (512 MB, Linux and
macOS), no file writing (Linux and macOS), an empty environment and a throwaway working folder.

**This is not a security sandbox.** The code can still read files the server can read and open network
connections. That is why it is off by default. Turn it on (`RUNNER_ENABLED=1`) only on your own machine or for a
small group you trust. Before opening it to strangers, run the runner in a locked-down container (no network,
read-only file system, for example gVisor or a separate service), or run the code on the device instead: the tracer
is standard-library Python, so it can also run in the browser or the iPad app with Pyodide.

To try it without the backend, run `python visualizer/serve.py` from the repo root (see `visualizer/README.md`).

## Handwriting recognition

`POST .../cells/{cell_id}/recognize` sends the cell's pen strokes to the recognition service (`ml/serve.py`, set
`RECOGNIZER_URL`) and returns `{"code": "...", "lines": [{"text": "...", "indent": 0}, ...]}`. Nothing is saved, so
the app can show the result for the user to correct and then save it with `PATCH`. Add `?save=true` to store the
result as the code cell's `code` straight away.

## Supabase

For the iOS app's Supabase sign-in, point the API at the same project (Project Settings > API / JWT Keys):

```
JWT_JWKS_URL=https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json
JWT_ISSUER=https://<project-ref>.supabase.co/auth/v1
JWT_AUDIENCE=authenticated
```

New Supabase projects sign tokens with asymmetric keys (ES256), which is what `JWT_JWKS_URL` verifies. Older
projects that still use the shared "JWT secret" (HS256) can set `JWT_SECRET` instead (with the same issuer and
audience). For Postgres, use the project's connection string as `DATABASE_URL`
(`postgresql+psycopg://...`, after `pip install "psycopg[binary]"`).

To test that path locally without Supabase, `scripts/dev_jwks.py` serves a fake JWKS and writes a matching
private key; run the API with `JWT_JWKS_URL=http://localhost:9999/jwks.json JWT_AUDIENCE=authenticated
JWT_ISSUER=http://localhost:54321/auth/v1` and the smoke test with `SMOKE_PRIVATE_KEY=scripts/dev_jwt_private.pem`
plus the same audience and issuer.

## Deploying

`Dockerfile` builds a container that runs the API with uvicorn (`docker build -t devpad-api backend`). It has not
been built or run on the machine this was written on, so do a test deploy before relying on it. Any host that runs
a container works (Render, Fly.io, Railway, Cloud Run...). Set these as the host's secrets/environment, never in git:

| Variable | Value |
|---|---|
| `DATABASE_URL` | `postgresql+psycopg://user:password@host:5432/dbname`. Supabase's Postgres works: Project Settings > Database > Connection string. Use the pooler (IPv4) string if your host has no IPv6. |
| `JWT_JWKS_URL`, `JWT_ISSUER`, `JWT_AUDIENCE` | See "Supabase" above |
| `CORS_ORIGINS` | Your web origin(s), comma-separated. Native iOS requests aren't subject to CORS. |
| `FORWARDED_ALLOW_IPS` | Your host's proxy IP(s), so rate limiting sees real client IPs. Leave unset to ignore `X-Forwarded-For`. |
| `ENABLE_DOCS` | `0` (the image's default) hides `/docs`; set `1` to see it |

Notes:
- Run one worker/instance. The rate limiter's counters live in memory, so more than one would each allow the full
  limit. Move it to Redis before scaling out.
- Tables are created on startup, with no migrations yet. Adding a column later means a migration (Alembic) or
  recreating the table, so settle the schema before real users have data.
- Terminate HTTPS at the host (the app is plain HTTP behind it), and cap request size there too.
- After deploying, run the smoke test against it with a real token:
  `API_URL=https://your-host SMOKE_TOKEN=<access token> python scripts/smoke_test.py`.
- Postgres has been tried: the smoke test passed against a Supabase Postgres database (session pooler) on 2026-11-13.

### Supabase Postgres: lock the tables down
Tables the app creates in Supabase's `public` schema are also reachable through Supabase's own REST API with the
publishable key unless row-level security (RLS) is on. Right after the server first creates the tables, run this in
the Supabase SQL editor (the backend connects as `postgres`, which bypasses RLS, so it keeps working):

```sql
alter table public.users     enable row level security;
alter table public.folders   enable row level security;
alter table public.notebooks enable row level security;
alter table public.pages     enable row level security;
alter table public.cells     enable row level security;
```

With RLS on and no policies, the REST API returns nothing for these tables. Check the Table Editor shows "RLS enabled".
Use the **session pooler** connection string (port 5432); the transaction pooler (port 6543) doesn't suit this code.
Add the same SQL after any new table is created (for example by a future migration).

### Deploying on Render
Render's screens may differ slightly from these steps. The quickest way is the Blueprint in `render.yaml` at the
repo root: New > Blueprint, pick the repo and branch, and fill in the values it asks for. Or set it up by hand:
1. New > Web Service, connect the GitHub repo, and pick the branch to deploy (`main` once the PR is merged).
2. Root Directory `backend`, Runtime Docker (it uses `backend/Dockerfile`). One instance.
3. Health check path `/health`.
4. Environment: `DATABASE_URL`, `JWT_JWKS_URL`, `JWT_ISSUER`, `JWT_AUDIENCE`, `CORS_ORIGINS` (values in the table above). Enter
   the database password here, as a secret.
5. Deploy, then run `API_URL=https://<your-service>.onrender.com SMOKE_TOKEN=<access token> python scripts/smoke_test.py`.
6. Put the service URL in the iOS app's `DEVPAD_API_URL`. Free instances sleep when idle, so the first request can be slow.

## Known limitations
- With `JWT_SECRET` (HS256), `JWT_ISSUER` and `JWT_AUDIENCE` are still optional: if unset, those checks are skipped.
  With `JWT_JWKS_URL` they are required.
- The code runner is not a security sandbox (see "Code runner").
- No migrations yet (tables are created on startup).
- The body-size limit checks only the declared `Content-Length`; also cap size at the host.
- Rate-limit counters are in memory (single instance only).
- Quota checks (count then insert) can be raced slightly.

See `../PROJECT.md` for the roadmap, changelog and a file-by-file architecture guide.

## Authentication, ownership, limits

- Every route except `/health` needs `Authorization: Bearer <JWT>` from your identity provider
  (Supabase, Auth0, Clerk, Firebase...). The token must be signed, unexpired, and carry `sub`; `sub` is the user id.
  Users are created on first request. In `/docs`, use **Authorize** to paste a token.
- Folders and notebooks belong to the user that created them (pages and cells through their notebook). Other
  people's resources return **404**, never 403, so ids can't be probed.
- Rate limits are per user (reads and writes counted separately) and per client IP for requests without a valid
  token. Over the limit: **429** with `Retry-After`. The counters are in memory, so with several workers
  use a shared store (Redis) instead.
- Limits: 100k chars of code per cell, 10k points per stroke, 5k strokes per cell, and per-user quotas (see
  `app/config.py`). `GET /folders` and `GET /notebooks` take `limit` (max 500) and `offset`.
- `owner_id` (folders, notebooks), `Page.title` and `Cell.kind` were added after the first version, so delete an
  existing `devpad.db` once.

Tables are created on startup if they don't exist. There are no migrations yet, so after changing
`app/models.py`, delete `devpad.db` (or add Alembic once the schema settles).

## Structure

Folder -> Notebook -> Page -> Cell -> Stroke

- A **cell** is a block on a page, with a fixed `kind`: `code` (the default: `code` + `language`, optionally
  with the strokes that represent it), `text` (typed text, kept in `code`, e.g. `language: "markdown"`), or
  `ink` (freehand strokes). Python code cells can be run (see "Code runner").
- A page has an optional `title` (up to 200 characters, empty = untitled), set on create or with `PATCH`.
- Notebooks keep their pages in order (`page_order`); pages keep their cells in order (`cells`).
- A notebook is created with one blank page and must always keep at least one. A page can have no cells.
- Folders can only be deleted when empty.

| Resource | Endpoints |
|---|---|
| Folders | `POST/GET /folders`, `GET/PATCH/DELETE /folders/{id}` |
| Notebooks | `POST/GET /notebooks`, `GET/PATCH/DELETE /notebooks/{id}` |
| Pages | `GET/POST /notebooks/{id}/pages`, `GET/PATCH/DELETE /notebooks/{id}/pages/{page_id}` |
| Cells | `GET/POST .../pages/{page_id}/cells`, `GET/PATCH/DELETE .../cells/{cell_id}` |
| Strokes | `POST/PUT .../cells/{cell_id}/strokes`, `DELETE .../strokes/{stroke_id}` |
| Run | `POST /run`, `POST .../cells/{cell_id}/run` |
| Handwriting | `POST .../cells/{cell_id}/recognize` |

- Reorder pages: `PATCH /notebooks/{id}` with the full new `page_order`.
- Reorder cells: `PATCH .../pages/{page_id}` with the full new `cell_order`.
- Move to the library root: `PATCH` with `"folder_id": null` (notebooks) or `"parent_id": null` (folders).
- Insert at an index: `POST` a page or cell with `"position": n` (defaults to the end).
- Place a block on the page: `POST` or `PATCH` a cell with `"frame": {"x", "y", "width", "height"}` in page points
  (the page is 820 x 1100). `"frame": null` takes it off the page; cells without a frame are stacked by the app.
  The `frame` column is added to an existing `cells` table on startup (`add_missing_columns` in `app/db.py`).

## Layout

| Path | |
|---|---|
| `app/main.py` | App, CORS, router registration |
| `app/config.py` | Settings from environment variables, size limits and quotas |
| `app/auth.py` | JWT validation, current user, rate-limit hook |
| `app/ratelimit.py` | Sliding-window limiter and quota check |
| `app/db.py` | Engine, session, `DB` dependency |
| `app/models.py` | SQLAlchemy tables |
| `app/schemas.py` | Pydantic request/response models |
| `app/routes/` | One router per resource, plus `run.py` and `recognize.py` |
| `app/runner/` | Runs code in a separate process (`__init__.py`) and records each step (`tracer.py`) |
| `tests/` | pytest suite |
