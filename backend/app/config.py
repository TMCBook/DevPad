import os

# SQLite file by default; set e.g. postgresql+psycopg://user:pass@host/devpad in production.
DATABASE_URL = os.environ.get("DATABASE_URL", "sqlite:///./devpad.db")

# Comma-separated list of allowed origins, or "*" for any.
CORS_ORIGINS = [o.strip() for o in os.environ.get("CORS_ORIGINS", "*").split(",")]

# ---------- Authentication ----------
# Requests carry `Authorization: Bearer <JWT>` issued by an external identity provider (Supabase, Auth0, Clerk, Firebase...).
# Set JWT_JWKS_URL for providers that sign with RS256/ES256 (recommended), or JWT_SECRET for HS256 (e.g. Supabase's
# legacy shared secret). With neither set, every authenticated route answers 503 rather than running open.
JWT_JWKS_URL = os.environ.get("JWT_JWKS_URL")
JWT_SECRET = os.environ.get("JWT_SECRET")
JWT_AUDIENCE = os.environ.get("JWT_AUDIENCE")  # checked when set
JWT_ISSUER = os.environ.get("JWT_ISSUER")      # checked when set

# ---------- Rate limiting (requests per minute, per user; per client IP for unauthenticated requests) ----------
RATE_LIMIT_READ = int(os.environ.get("RATE_LIMIT_READ", "240"))
RATE_LIMIT_WRITE = int(os.environ.get("RATE_LIMIT_WRITE", "120"))
RATE_LIMIT_ANON = int(os.environ.get("RATE_LIMIT_ANON", "20"))
RATE_LIMIT_WINDOW_SECONDS = 60

# ---------- Size limits ----------
MAX_BODY_BYTES = int(os.environ.get("MAX_BODY_BYTES", str(5 * 1024 * 1024)))
MAX_CODE_CHARS = 100_000
MAX_POINTS_PER_STROKE = 10_000
MAX_STROKES_PER_CELL = 5_000

# Per-user quotas.
MAX_FOLDERS = 1_000
MAX_NOTEBOOKS = 500
MAX_PAGES_PER_NOTEBOOK = 1_000
MAX_CELLS_PER_PAGE = 500

# Interactive docs (/docs, /redoc, /openapi.json). Turn off in production.
ENABLE_DOCS = os.environ.get("ENABLE_DOCS", "1") == "1"

# ---------- Code runner (POST /run) ----------
# Off by default: the runner limits time, memory and output, but it is not a security sandbox (see app/runner).
RUNNER_ENABLED = os.environ.get("RUNNER_ENABLED", "0") == "1"
RUNNER_TIMEOUT_SECONDS = float(os.environ.get("RUNNER_TIMEOUT_SECONDS", "5"))
RUNNER_MAX_STEPS = int(os.environ.get("RUNNER_MAX_STEPS", "1000"))
RATE_LIMIT_RUN = int(os.environ.get("RATE_LIMIT_RUN", "30"))   # runs per minute, per user
MAX_RUN_CODE_CHARS = 20_000

# ---------- Handwriting recognition (POST .../cells/{id}/recognize) ----------
# URL of the recognition service in ml/serve.py, e.g. http://localhost:8800. Unset: the endpoint answers 503.
RECOGNIZER_URL = os.environ.get("RECOGNIZER_URL", "").rstrip("/")
RECOGNIZER_TIMEOUT_SECONDS = float(os.environ.get("RECOGNIZER_TIMEOUT_SECONDS", "60"))
RATE_LIMIT_RECOGNIZE = int(os.environ.get("RATE_LIMIT_RECOGNIZE", "20"))


def check_auth_settings() -> None:
    """Refuse to start with a key server but no issuer/audience: tokens from other projects would be accepted."""
    if JWT_JWKS_URL and not (JWT_ISSUER and JWT_AUDIENCE):
        raise RuntimeError("JWT_JWKS_URL is set, so JWT_ISSUER and JWT_AUDIENCE must be set too")
