# moonlight-serve

`scripts/moonlight-serve/moonlight-serve` serves an `irm | iex` setup that installs Sunshine on a Windows machine and pairs it with the Moonlight of the machine running it. Same shape as [rclone-serve](../templates/ssm-rclone-serve.md): persisted password in the state dir, setup script in a private temp dir. The URL token is new on every run, unlike there: nothing on Windows uses the URL after pairing.

## How pairing works without typing a PIN

1. Windows (elevated) installs Sunshine with winget, sets the web UI credentials with `sunshine.exe --creds` and restarts `SunshineService`, which only reads them at start. It skips this when `GET /api/config` already answers 200 with our credentials.
2. Windows requests `/<token>/ready`. The server takes the Windows address from the connection (`SOCAT_PEERADDR`) and passes it through a fifo to the main loop.
3. Linux runs `moonlight pair <ip> --pin <pin>`. The PIN is generated per run and baked into the setup script.
4. Windows polls Sunshine's local API and posts the PIN to `POST /api/pin` once the request is pending.

## Facts checked in the sources

- Sunshine's API is HTTPS on 47990 with a self signed certificate, basic auth, and only reachable from the address classes `origin_web_ui_allowed` permits. That's why Windows submits the PIN to itself instead of Linux doing it.
- CSRF protection (`validate_csrf_token` in `src/confighttp.cpp`) lets a request without `Origin` and `Referer` through. curl sends neither.
- Sunshine master wants a `pairing_id` in `POST /api/pin`, taken from `GET /api/pin` (`{"pairings":[{"id":...}]}`). Older releases have no GET and take `{"pin","name"}` for whichever request is waiting. The setup handles both: no `pairings` in the answer means one post with an empty id.
- With no credentials set, the API redirects to `/welcome`, so any status other than 200 means "set the credentials".
- `moonlight pair` (`app/cli/pair.cpp`, `app/gui/CliPair.qml`) opens a window and ends in a dialog either way: "completed" or "already paired". Someone has to confirm it, the script can't.

## Decisions

- `socat` with an exported bash function (`httpHandle`) is the server, not `rclone serve http`: the callback needs the peer address and a static file server has no way to hand it over.
- `moonlight` comes from `PATH`, it's not a `runtimeInput`. Pairing has to land in the config of the one the user streams with, which for the nixpak override is the fake home.
- The setup requires an elevated PowerShell, the opposite of rclone-serve.
- Host only. It refuses to run with `NYX_SBX_ID` set or without `XDG_RUNTIME_DIR`: the nixpak moonlight panics without the latter, and a sandbox home would keep the pairing. Without the check that only surfaced after Windows was already set up. To test from a sandbox run it with `env -u NYX_SBX_ID XDG_RUNTIME_DIR=<temp dir>`.
- `user.nix` preserves `.local/state/moonlight-serve`. It only holds the web UI password. Losing it makes the next setup reset that login and restart Sunshine, pairings are unaffected.

## Testing

- The package is a `writeShellApplication`: `nix build .#moonlight-serve` runs shellcheck, and the script runs under `set -euo pipefail` there. `read -r -d ''` heredocs return 1 and would end it, hence `$(cat << 'EOF')`.
- Linux half: run it with `--bind 127.0.0.1 --port <free> --moonlight <fake script>` and a temp `XDG_STATE_HOME`, then curl `setup.txt` and `ready`.
- Windows half without Windows: `nix run --inputs-from . nixpkgs#powershell`, fetch `setup.txt`, drop the two `$elevated` lines with `-replace`, and define `curl.exe`, `Get-Service`, `Start-Service` and `Restart-Service` as functions before `Invoke-Expression`. `$env:ProgramFiles` can point at a directory with a fake `Sunshine/sunshine.exe`. This covers the control flow of both API generations, nothing Windows specific.

## Verified against a real machine

Run against Windows 10 with PowerShell 5.1 and Sunshine 2025.924 (the release with the older PIN API, no `GET /api/pin`): credentials set with `--creds`, service restart, callback, a real `moonlight pair` and the PIN post, 13s in total. A rerun with matching credentials leaves the service alone (same sunshine PID).

- A real Moonlight works without a display, which makes the whole pairing testable from a sandbox: `nix build --inputs-from . nixpkgs#moonlight-qt`, then run it with a throwaway `HOME` and `XDG_RUNTIME_DIR`, `QT_QPA_PLATFORM=offscreen` and `QT_QUICK_BACKEND=software` under `timeout`, since nobody can confirm its dialog. Pass a wrapper doing that as `--moonlight`. It gets a new client identity, so it pairs even where the user's own Moonlight already is.
- The host firewall only has the user's ports open. Bind to `127.0.0.1` with `--host 127.0.0.1` and hand the port to Windows with `ssh -R`. The callback then comes from `127.0.0.1`, so the wrapper has to replace the address with the real one.
- Clean up through Sunshine's state file: copy `C:\Program Files\Sunshine\config\sunshine_state.json` before the test, and afterwards stop the service, copy it back and start it. That restores the web UI credentials and drops the test client in one go. The file holds `username`, `salt`, `password` and the paired clients under `root.named_devices`.
- A rerun on a machine that is already paired waits out the full 90s on Windows, because Moonlight never asks for a PIN and Windows can't tell.
- `Write-Error` output of the setup doesn't show up over ssh (it's in the CLIXML stream), `Write-Host` does.
- The ssh access notes in [rclone-serve](../templates/ssm-rclone-serve.md) apply.

Still unverified: a first install through winget (Sunshine was already installed), the newer `pairing_id` API against a real Sunshine, and whether a Moonlight that is already open drops the newly paired host when it next saves its host list.
