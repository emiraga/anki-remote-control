# AnkiRemote

Control Anki's reviewer from an Apple Watch. The watch app (`AnkiRemote/`) finds
the Anki add-on (`anki_addon/`) via Bonjour and sends it HTTP commands.

## Anki add-on

Runs inside Anki: an HTTP server on port 27701, advertised via Bonjour as
`_ankiremote._tcp` (TXT record carries `ip` and `port`).

| Endpoint                | Action                                                   |
|-------------------------|----------------------------------------------------------|
| `GET  /state[?after=V]` | current view; with `after`, long-polls until it changes  |
| `GET  /decks`           | decks with due counts, in deck-browser order             |
| `POST /study`           | start reviewing the selected deck                        |
| `POST /study/<deck_id>` | select a deck and start reviewing it                     |
| `POST /reveal`          | show answer (question side only)                         |
| `POST /undo`            | undo last operation                                      |
| `POST /replay`          | replay audio                                             |
| `POST /answer/again`    | rate Again (answer side only)                            |
| `POST /answer/good`     | rate Good (answer side only)                             |
| `POST /custom/<0-9>`    | Ctrl+Shift+<n> (system keystroke)                        |
| `GET  /health`          | health check                                             |

`/state` returns `{instance, version, view, deck}` where `view` is `question`,
`answer`, `decks` (deck list/overview), `finished` (nothing due) or `other`.
`version` increases on every change Anki reports through its GUI hooks; the
watch long-polls with the last version it saw, and the server answers as soon as
it differs (or after 25 s).

Built-in commands call Anki's reviewer APIs directly (no window focus needed),
wait until their effect is visible, and return the resulting `state`. They
return `409 not_applicable` (also with `state`) when they don't apply to what
Anki shows, e.g. `/reveal` when the answer is already shown, so a repeated or
stale command never grades a card. Custom commands post a real system
keystroke, so Anki needs Accessibility permission (System Settings > Privacy &
Security > Accessibility) for those.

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
./anki_remote_client.py state           # add --after V to long-poll
./anki_remote_client.py decks           # also: study, study-deck <id>
./anki_remote_client.py discover        # show the Bonjour advertisement
./anki_remote_client.py --discover good # resolve the server via Bonjour, like the watch
```
