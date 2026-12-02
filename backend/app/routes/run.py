"""Running code: POST /run for any code, or POST .../cells/{id}/run for a saved code cell."""
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from app import config
from app.auth import CurrentUser
from app.db import DB
from app.ratelimit import limiter
from app.routes.cells import get_cell
from app.runner import run_code

router = APIRouter(tags=["run"])


class RunRequest(BaseModel):
    code: str = Field(max_length=config.MAX_RUN_CODE_CHARS)
    language: Literal["python"] = "python"


def _run(user_id: str, code: str) -> dict:
    if not config.RUNNER_ENABLED:
        raise HTTPException(503, "Running code is turned off on this server (RUNNER_ENABLED)")
    if len(code) > config.MAX_RUN_CODE_CHARS:
        raise HTTPException(413, f"Code can be at most {config.MAX_RUN_CODE_CHARS} characters")
    limiter.check(f"user:{user_id}:run", config.RATE_LIMIT_RUN)
    return run_code(code, timeout=config.RUNNER_TIMEOUT_SECONDS, max_steps=config.RUNNER_MAX_STEPS)


@router.post("/run")
def run(body: RunRequest, user: CurrentUser):
    """Run Python code and return a step-by-step trace for the visualizer (format: app/runner/tracer.py).

    Errors in the user's code are part of a normal 200 answer, in the trace's `error` field."""
    return _run(user.id, body.code)


@router.post("/notebooks/{notebook_id}/pages/{page_id}/cells/{cell_id}/run")
def run_cell(notebook_id: UUID, page_id: UUID, cell_id: UUID, db: DB, user: CurrentUser):
    """Run a saved code cell's code. Only Python cells can run for now."""
    cell = get_cell(db, user, notebook_id, page_id, cell_id)
    if cell.kind != "code":
        raise HTTPException(400, "Only code cells can run")
    if (cell.language or "").lower() != "python":
        raise HTTPException(400, "Only Python can run for now")
    return _run(user.id, cell.code or "")
