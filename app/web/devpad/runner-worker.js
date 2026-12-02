// Runs the tracer (backend/app/runner/tracer.py) in the browser with Pyodide, so the user's code never reaches a
// server. It runs in a worker so the page can stop it (worker.terminate()) if the code never finishes.
//
// Each page has a session that keeps its variables between runs, like a Jupyter notebook. If the worker was
// restarted (which loses every session), the page's `history` (the blocks run since Restart) is replayed first.
//
// Messages in:  {type: "run", id, session, label, code, history, maxSteps}
//               {type: "reset", session}                  forget a page's variables
// Messages out: {type: "ready"} once Python has loaded, {type: "result", id, trace} or {type: "error", id, message}
"use strict";

const PYODIDE_VERSION = "0.26.4";
const PYODIDE_URL = `https://cdn.jsdelivr.net/pyodide/v${PYODIDE_VERSION}/full/`;
const TRACER_URL = new URL("tracer.py", self.location.href).href;

importScripts(PYODIDE_URL + "pyodide.js");

const HELPERS = `
import json as _json

def _new_session(history):
    session = Session()
    for i, code in enumerate(history):
        session.run(code, label=f"Earlier block {i + 1}", record=False)
    return session

def _run_json(session, code, label, max_steps):
    return _json.dumps(session.run(code, label=label, max_steps=max_steps))
`;

const ready = (async () => {
  const [pyodide, tracerSource] = await Promise.all([
    loadPyodide({ indexURL: PYODIDE_URL }),
    fetch(TRACER_URL).then((r) => {
      if (!r.ok) throw new Error(`Couldn't load tracer.py (HTTP ${r.status})`);
      return r.text();
    }),
  ]);
  // Its own namespace, so the tracer's `if __name__ == "__main__"` block doesn't run.
  const namespace = pyodide.toPy({ __name__: "devpad_tracer" });
  pyodide.runPython(tracerSource, { globals: namespace });
  pyodide.runPython(HELPERS, { globals: namespace });
  self.postMessage({ type: "ready" });
  return { namespace, newSession: namespace.get("_new_session"), runJson: namespace.get("_run_json") };
})();

const sessions = new Map();   // page session id -> Python Session

self.onmessage = async (event) => {
  const message = event.data;
  if (message.type === "reset") {
    const session = sessions.get(message.session);
    if (session) { session.destroy(); sessions.delete(message.session); }
    return;
  }
  const { id, session: sessionId, label, code, history, maxSteps } = message;
  try {
    const { newSession, runJson } = await ready;
    if (!sessions.has(sessionId)) sessions.set(sessionId, newSession(history || []));
    const json = runJson(sessions.get(sessionId), code, label || "This block", maxSteps || 1000);
    self.postMessage({ type: "result", id, trace: JSON.parse(json) });
  } catch (e) {
    self.postMessage({ type: "error", id, message: String(e && e.message || e) });
  }
};

ready.catch((e) => self.postMessage({ type: "error", id: null, message: `Python didn't load: ${e.message || e}` }));
