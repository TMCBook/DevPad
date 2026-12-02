"""Running code: POST /run for any code, or POST .../cells/{id}/run for a saved code cell.

Blocks on a page share variables, like a Jupyter notebook. The server keeps nothing between requests, so the code of
the blocks run before this one comes with the request ("history") and runs first. (The iPad app runs code on the
device and keeps the variables there; this is the fallback.)
"""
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
MAX_HISTORY_BLOCKS = 100


class RunRequest(BaseModel):
    code: str = Field(max_length=config.MAX_RUN_CODE_CHARS)
    history: list[str] = Field(default_factory=list, max_length=MAX_HISTORY_BLOCKS)
    language: Literal["python"] = "python"


def _is_python_code(cell) -> bool:
    return cell.kind == "code" and (cell.language or "").lower() == "python"


def _run(user_id: str, code: str, history: list[str]) -> dict:
    if not config.RUNNER_ENABLED:
        raise HTTPException(503, "Running code is turned off on this server (RUNNER_ENABLED)")
    if len(code) + sum(len(h) for h in history) > config.MAX_RUN_CODE_CHARS:
        raise HTTPException(413, f"Code (with earlier blocks) can be at most {config.MAX_RUN_CODE_CHARS} characters")
    limiter.check(f"user:{user_id}:run", config.RATE_LIMIT_RUN)
    return run_code(code, history=history, timeout=config.RUNNER_TIMEOUT_SECONDS, max_steps=config.RUNNER_MAX_STEPS)


@router.post("/run")
def run(body: RunRequest, user: CurrentUser):
    """Run Python code and return a step-by-step trace for the visualizer (format: app/runner/tracer.py).

    `history`: code of the blocks run before this one, oldest first; they run first so this code sees their
    variables. Errors in the user's code are part of a normal 200 answer, in the trace's `error` field."""
    return _run(user.id, body.code, body.history)


@router.post("/notebooks/{notebook_id}/pages/{page_id}/cells/{cell_id}/run")
def run_cell(notebook_id: UUID, page_id: UUID, cell_id: UUID, db: DB, user: CurrentUser):
    """Run a saved Python code cell. The Python code cells above it on the page run first, so it sees their
    variables, as if they had been run in order from the top."""
    cell = get_cell(db, user, notebook_id, page_id, cell_id)
    if cell.kind != "code":
        raise HTTPException(400, "Only code cells can run")
    if not _is_python_code(cell):
        raise HTTPException(400, "Only Python can run for now")
    history = [c.code or "" for c in cell.page.cells[:cell.position] if _is_python_code(c)]
    return _run(user.id, cell.code or "", history)
