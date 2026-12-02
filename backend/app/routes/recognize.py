"""Handwriting to code: sends a cell's strokes to the recognition service (ml/serve.py) and returns the code it read."""
import json
import urllib.error
import urllib.request
from uuid import UUID

from fastapi import APIRouter, HTTPException

from app import config
from app.auth import CurrentUser
from app.db import DB
from app.ratelimit import limiter
from app.routes.cells import _touch, get_cell

router = APIRouter(tags=["recognize"])


def _call_recognizer(strokes: list[dict]) -> dict:
    request = urllib.request.Request(
        f"{config.RECOGNIZER_URL}/recognize",
        data=json.dumps({"strokes": strokes}).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=config.RECOGNIZER_TIMEOUT_SECONDS) as response:
            result = json.loads(response.read())
    except urllib.error.HTTPError as e:
        if e.code == 422:
            raise HTTPException(400, "The recognizer couldn't read these strokes") from e
        raise HTTPException(502, "The handwriting recognizer failed") from e
    except (urllib.error.URLError, TimeoutError, ValueError) as e:
        raise HTTPException(502, "The handwriting recognizer is unreachable") from e
    if not isinstance(result, dict) or not isinstance(result.get("code"), str):
        raise HTTPException(502, "The handwriting recognizer gave an unexpected answer")
    return result


@router.post("/notebooks/{notebook_id}/pages/{page_id}/cells/{cell_id}/recognize")
def recognize_cell(notebook_id: UUID, page_id: UUID, cell_id: UUID, db: DB, user: CurrentUser, save: bool = False):
    """Read the cell's handwriting as code. Returns {"code": str, "lines": [{"text", "indent"}]}.

    With `?save=true` on a code cell, the result is also stored as the cell's code. Otherwise nothing changes, so the
    app can show the result for the user to correct before saving it with PATCH."""
    if not config.RECOGNIZER_URL:
        raise HTTPException(503, "Handwriting recognition is not set up on this server (RECOGNIZER_URL)")
    cell = get_cell(db, user, notebook_id, page_id, cell_id)
    pen = [s for s in cell.strokes or [] if s.get("tool", "pen") == "pen"]
    if not pen:
        raise HTTPException(400, "This cell has no handwriting to read")
    if save and cell.kind != "code":
        raise HTTPException(400, "Only code cells can save recognized code")
    limiter.check(f"user:{user.id}:recognize", config.RATE_LIMIT_RECOGNIZE)
    result = _call_recognizer(pen)
    answer = {"code": result["code"], "lines": result.get("lines", [])}
    if save:
        cell.code = answer["code"][:config.MAX_CODE_CHARS]
        _touch(cell)
    return answer
