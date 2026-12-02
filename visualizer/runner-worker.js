// Runs the tracer (backend/app/runner/tracer.py) in the browser with Pyodide, so the user's code never reaches a
// server. It runs in a worker so the page can stop it (worker.terminate()) if the code never finishes.
//
// Messages in:  {type: "run", id, code, maxSteps}
// Messages out: {type: "ready"} once Python has loaded, {type: "result", id, trace} or {type: "error", id, message}
"use strict";

const PYODIDE_VERSION = "0.26.4";
const PYODIDE_URL = `https://cdn.jsdelivr.net/pyodide/v${PYODIDE_VERSION}/full/`;
const TRACER_URL = new URL("tracer.py", self.location.href).href;

importScripts(PYODIDE_URL + "pyodide.js");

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
  pyodide.runPython("import json as _json", { globals: namespace });
  self.postMessage({ type: "ready" });
  return { pyodide, namespace };
})();

self.onmessage = async (event) => {
  const { id, code, maxSteps } = event.data;
  try {
    const { pyodide, namespace } = await ready;
    namespace.set("_code", code);
    namespace.set("_max_steps", maxSteps || 1000);
    const json = pyodide.runPython("_json.dumps(trace(_code, _max_steps))", { globals: namespace });
    self.postMessage({ type: "result", id, trace: JSON.parse(json) });
  } catch (e) {
    self.postMessage({ type: "error", id, message: String(e && e.message || e) });
  }
};

ready.catch((e) => self.postMessage({ type: "error", id: null, message: `Python didn't load: ${e.message || e}` }));
