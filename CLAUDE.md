# AnkiRemote

## Build

```sh
xcodebuild -project AnkiRemote/AnkiRemote.xcodeproj -scheme "AnkiRemote Watch App" -destination 'generic/platform=watchOS' build
```

## Anki add-on (`anki_addon/`)

Runs inside Anki's bundled Python (no extra deps; Flask comes with Anki, zeroconf
does not, so Bonjour uses `/usr/bin/dns-sd`). It is symlinked into
`~/Library/Application Support/Anki2/addons21/anki_remote_control`; Anki must be
restarted to pick up changes. Keep the Tools menu "Anki Remote: Hello" item as the
last step in `__init__.py` — it is the signal that the add-on loaded.

Lint/typecheck against Anki's Python:

```sh
uvx ruff check anki_addon anki_remote_client.py
uvx mypy --python-executable ~/Library/Application\ Support/AnkiProgramFiles/.venv/bin/python --ignore-missing-imports anki_addon
```

Logs: `~/Library/Application Support/Anki2/logs/addons/anki_remote_control/anki_remote_control.log`

Test client: `./anki_remote_client.py --help`
