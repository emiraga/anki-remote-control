# AnkiRemote

Control Anki's reviewer from an Apple Watch. The watch app (`AnkiRemote/`) finds
the Anki add-on (`anki_addon/`) via Bonjour and sends it HTTP commands.

## Anki add-on

Runs inside Anki: an HTTP server on port 27701, advertised via Bonjour as
`_ankiremote._tcp` (TXT record carries `ip` and `port`).

| Endpoint              | Action                                  |
|-----------------------|-----------------------------------------|
| `POST /reveal`        | Return (reveal answer)                  |
| `POST /undo`          | Cmd+Z (undo)                            |
| `POST /replay`        | R (replay audio)                        |
| `POST /answer/again`  | 1 (Again)                               |
| `POST /answer/good`   | 3 (Good)                                |
| `POST /custom/<0-9>`  | Ctrl+Shift+<n> (system keystroke)       |
| `GET  /health`        | health check                            |

Built-in commands trigger Anki's own shortcuts directly (no window focus needed)
and return `409 not_applicable` when Anki has no matching shortcut active, e.g.
`/reveal` outside the reviewer. Custom commands post a real system keystroke, so
Anki needs Accessibility permission (System Settings > Privacy & Security >
Accessibility) for those.

### Install (development)

Symlink the add-on into Anki's add-ons folder, then restart Anki:

```sh
ln -s "$PWD/anki_addon" ~/Library/Application\ Support/Anki2/addons21/anki_remote_control
```

The **Tools > Anki Remote: Hello** menu item is added last during startup: if
it is missing, the add-on failed to load (Anki shows the error).

### Logs

```sh
tail -F ~/Library/Application\ Support/Anki2/logs/addons/anki_remote_control/anki_remote_control.log
```

Debug-level lines can be enabled for the add-on in Tools > Add-ons.

### Test client

```sh
./anki_remote_client.py health
./anki_remote_client.py reveal          # also: undo, replay, again, good
./anki_remote_client.py custom 3
./anki_remote_client.py discover        # show the Bonjour advertisement
./anki_remote_client.py --discover good # resolve the server via Bonjour, like the watch
```
