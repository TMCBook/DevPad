"""Copies the shared web files into the Flutter app. Run it after changing any of them:

    python app/tool/sync_assets.py            (from the repo root)

The app can't read files outside its own folder, so these are copies. test/assets_in_sync_test.dart fails when a copy
is out of date.
"""
import shutil
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
APP = REPO / "app"

COPIES = {
    # The tracer the server runs, so code runs the same on the device.
    REPO / "backend/app/runner/tracer.py": [APP / "web/devpad/tracer.py", APP / "assets/runner/tracer.py"],
    # Runs the tracer in a browser worker (the web build).
    REPO / "visualizer/runner-worker.js": [APP / "web/devpad/runner-worker.js"],
    # The Python Tutor-style viewer, shown in embed mode.
    REPO / "visualizer/index.html": [APP / "web/devpad/visualizer.html", APP / "assets/visualizer/index.html"],
}


def main():
    for source, targets in COPIES.items():
        for target in targets:
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            print(f"{source.relative_to(REPO)} -> {target.relative_to(REPO)}")


if __name__ == "__main__":
    main()
