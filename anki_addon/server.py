"""HTTP server (Flask, bundled with Anki) receiving commands from the watch.

Endpoints:
    POST /reveal        - Return (reveal answer)
    POST /undo          - Cmd+Z (undo)
    POST /replay        - R (replay audio)
    POST /answer/again  - 1 (Again)
    POST /answer/good   - 3 (Good)
    POST /custom/<n>    - Ctrl+Shift+<n> where n is 0-9 (system keystroke)
    GET  /health        - health check
"""

from __future__ import annotations

import threading

from aqt.addons import AddonManager
from flask import Flask, jsonify, request
from werkzeug.exceptions import HTTPException
from werkzeug.serving import BaseWSGIServer, make_server

from .anki_actions import (
    NoActiveShortcut,
    press_ctrl_shift_digit,
    run_on_main_and_wait,
    trigger_shortcut,
)

# Anki writes "addon.<module>" loggers to logs/addons/<module>/<module>.log
logger = AddonManager.get_logger(__name__)
app = Flask(__name__)


@app.errorhandler(NoActiveShortcut)
def _handle_no_active_shortcut(exc: NoActiveShortcut):
    """Command not applicable in Anki's current state (e.g. not reviewing)."""
    logger.warning("%s", exc)
    return jsonify({"status": "error", "error": "not_applicable"}), 409


@app.errorhandler(Exception)
def _handle_unexpected(exc: Exception):
    """Log unexpected errors to the add-on log (Flask would only log to stdout)."""
    if isinstance(exc, HTTPException):  # 404, 405, ...: not a server bug
        return exc
    logger.exception("Unhandled error in %s %s", request.method, request.path)
    return jsonify({"status": "error", "error": "internal", "detail": str(exc)}), 500


def _shortcut_command(action: str, key: str):
    logger.info("POST %s from %s", request.path, request.remote_addr)
    run_on_main_and_wait(lambda: trigger_shortcut(key))
    return jsonify({"status": "ok", "action": action})


@app.post("/reveal")
def reveal():
    return _shortcut_command("reveal", "Return")


@app.post("/undo")
def undo():
    # Qt's "Ctrl" is Cmd on macOS.
    return _shortcut_command("undo", "Ctrl+Z")


@app.post("/replay")
def replay():
    return _shortcut_command("replay", "R")


@app.post("/answer/again")
def answer_again():
    return _shortcut_command("again", "1")


@app.post("/answer/good")
def answer_good():
    return _shortcut_command("good", "3")


@app.post("/custom/<int:n>")
def custom_command(n: int):
    logger.info("POST /custom/%d from %s", n, request.remote_addr)
    run_on_main_and_wait(lambda: press_ctrl_shift_digit(n))
    return jsonify({"status": "ok", "action": f"custom_{n}"})


@app.get("/health")
def health():
    logger.debug("GET /health from %s", request.remote_addr)
    return jsonify({"status": "ok"})


def start(port: int) -> BaseWSGIServer:
    """Bind the port (raises if taken) and serve on a daemon thread."""
    server = make_server("0.0.0.0", port, app, threaded=True)
    threading.Thread(target=server.serve_forever, name="anki-remote-http", daemon=True).start()
    logger.info("Anki Remote Control listening on http://0.0.0.0:%d", port)
    return server
