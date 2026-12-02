"""The /run, .../cells/{id}/run and .../cells/{id}/recognize endpoints."""
import pytest

from app import config
from app.routes import recognize

STROKE_ID = "6f1c2a4e-0000-4000-8000-000000000001"
INK = [{"id": STROKE_ID, "tool": "pen", "color": "#000000", "width": 2,
        "points": [{"x": 0, "y": 0, "t": 0, "pressure": 0.5}, {"x": 10, "y": 0, "t": 0.1, "pressure": 0.5}]}]


@pytest.fixture
def runner_on(monkeypatch):
    monkeypatch.setattr(config, "RUNNER_ENABLED", True)


def test_run_is_off_by_default(client):
    assert client.post("/run", json={"code": "print(1)"}).status_code == 503


def test_run_needs_sign_in(anon_client, runner_on):
    assert anon_client.post("/run", json={"code": "print(1)"}).status_code == 401


def test_run_returns_a_trace(client, runner_on):
    r = client.post("/run", json={"code": "x = 2\nprint(x * 3)\n"})
    assert r.status_code == 200
    body = r.json()
    assert body["stdout"] == "6\n" and body["error"] is None and len(body["steps"]) >= 2


def test_user_errors_are_a_normal_answer(client, runner_on):
    body = client.post("/run", json={"code": "1/0"}).json()
    assert body["error"]["type"] == "ZeroDivisionError"


def test_run_rejects_other_languages_and_long_code(client, runner_on):
    assert client.post("/run", json={"code": "x", "language": "ruby"}).status_code == 422
    assert client.post("/run", json={"code": "x" * (config.MAX_RUN_CODE_CHARS + 1)}).status_code == 422


def test_run_has_its_own_rate_limit(client, runner_on, monkeypatch):
    monkeypatch.setattr(config, "RATE_LIMIT_RUN", 2)
    codes = [client.post("/run", json={"code": "pass"}).status_code for _ in range(3)]
    assert codes == [200, 200, 429]


def test_run_a_saved_cell(client, other_client, page_url, runner_on):
    cell = client.post(f"{page_url}/cells", json={"code": "print('hi')"}).json()
    r = client.post(f"{page_url}/cells/{cell['id']}/run")
    assert r.status_code == 200 and r.json()["stdout"] == "hi\n"
    assert other_client.post(f"{page_url}/cells/{cell['id']}/run").status_code == 404

    text = client.post(f"{page_url}/cells", json={"kind": "text", "code": "notes"}).json()
    assert client.post(f"{page_url}/cells/{text['id']}/run").status_code == 400
    js = client.post(f"{page_url}/cells", json={"language": "javascript", "code": "1"}).json()
    assert client.post(f"{page_url}/cells/{js['id']}/run").status_code == 400


def test_run_with_earlier_blocks(client, runner_on):
    body = client.post("/run", json={"code": "print(x * 2)", "history": ["x = 1", "x = x + 20"]}).json()
    assert body["error"] is None and body["stdout"] == "42\n"
    too_long = ["x" * 15_000, "y" * 6_000]
    assert client.post("/run", json={"code": "pass", "history": too_long}).status_code == 413


def test_a_saved_cell_sees_the_code_cells_above_it(client, page_url, runner_on):
    first = client.post(f"{page_url}/cells", json={"code": "total = 10"}).json()
    client.post(f"{page_url}/cells", json={"kind": "text", "code": "notes in between"})
    client.post(f"{page_url}/cells", json={"language": "javascript", "code": "let total = 0"})
    last = client.post(f"{page_url}/cells", json={"code": "print(total + 1)"}).json()
    client.post(f"{page_url}/cells", json={"code": "total = 999"})            # below: not run first
    assert client.post(f"{page_url}/cells/{last['id']}/run").json()["stdout"] == "11\n"
    assert client.post(f"{page_url}/cells/{first['id']}/run").json()["error"] is None


# ---------- recognize ----------

@pytest.fixture
def recognizer(monkeypatch):
    calls = []

    def fake(strokes):
        calls.append(strokes)
        return {"code": "x = 1\nprint(x)", "lines": [{"text": "x = 1", "indent": 0}, {"text": "print(x)", "indent": 0}]}

    monkeypatch.setattr(config, "RECOGNIZER_URL", "http://recognizer.test")
    monkeypatch.setattr(recognize, "_call_recognizer", fake)
    return calls


def test_recognize_is_off_without_a_service(client, page_url):
    cell = client.post(f"{page_url}/cells", json={"strokes": INK}).json()
    assert client.post(f"{page_url}/cells/{cell['id']}/recognize").status_code == 503


def test_recognize_returns_code_without_saving(client, page_url, recognizer):
    cell = client.post(f"{page_url}/cells", json={"strokes": INK}).json()
    r = client.post(f"{page_url}/cells/{cell['id']}/recognize")
    assert r.status_code == 200 and r.json()["code"] == "x = 1\nprint(x)"
    assert recognizer[0][0]["id"] == STROKE_ID
    assert client.get(f"{page_url}/cells/{cell['id']}").json()["code"] == ""


def test_recognize_and_save(client, page_url, recognizer):
    cell = client.post(f"{page_url}/cells", json={"strokes": INK}).json()
    assert client.post(f"{page_url}/cells/{cell['id']}/recognize?save=true").status_code == 200
    assert client.get(f"{page_url}/cells/{cell['id']}").json()["code"] == "x = 1\nprint(x)"


def test_recognize_needs_handwriting_and_ownership(client, other_client, page_url, recognizer):
    empty = client.post(f"{page_url}/cells", json={}).json()
    assert client.post(f"{page_url}/cells/{empty['id']}/recognize").status_code == 400
    cell = client.post(f"{page_url}/cells", json={"strokes": INK}).json()
    assert other_client.post(f"{page_url}/cells/{cell['id']}/recognize").status_code == 404
    ink = client.post(f"{page_url}/cells", json={"kind": "ink", "strokes": INK}).json()
    assert client.post(f"{page_url}/cells/{ink['id']}/recognize?save=true").status_code == 400
    assert recognizer == []


def test_recognizer_unreachable_gives_502(client, page_url, monkeypatch):
    monkeypatch.setattr(config, "RECOGNIZER_URL", "http://127.0.0.1:9")    # nothing listens on port 9
    monkeypatch.setattr(config, "RECOGNIZER_TIMEOUT_SECONDS", 2)
    cell = client.post(f"{page_url}/cells", json={"strokes": INK}).json()
    assert client.post(f"{page_url}/cells/{cell['id']}/recognize").status_code == 502


def test_startup_refuses_key_server_without_issuer(monkeypatch):
    monkeypatch.setattr(config, "JWT_JWKS_URL", "https://example.supabase.co/auth/v1/.well-known/jwks.json")
    monkeypatch.setattr(config, "JWT_ISSUER", None)
    with pytest.raises(RuntimeError):
        config.check_auth_settings()
