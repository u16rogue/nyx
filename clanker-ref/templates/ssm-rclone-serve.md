# rclone-serve

`templates/ssm/.ssm/scripts/rclone-serve` serves directories over sftp/webdav and prints an `irm | iex` line for Windows. Read only (the default), the setup keeps a local copy in `%TEMP%\rclone-serve\<remote>` and maps it with `subst`. `--rw` mounts with rclone + WinFsp instead, because writes have to reach Linux.

## Why a local copy and not a mount

A mount can't reliably show a rebuild. Measured on winslp:

- WinFsp only takes a file's new size and content on open when nothing else has it open (`FspFileNodeTrySetFileInfoAndSecurityOnOpen` in `src/sys/file.c` returns early on `OpenCount > 1`). rclone's `cmd/cmount` never calls WinFsp's notify, and the sftp backend has no ChangeNotify, so nothing else refreshes it. While anything holds the exe, every launch runs the old build. On the user's desktop that was Explorer (an Explorer refresh fixed it). Reproduced without a desktop by holding `LoadLibraryExW(path, 0, 0x22)`, the icon-extraction style load.
- Dead ends against that, all measured: `--vfs-cache-mode off`/`writes` (`full` is even worse: a file that went through the VFS cache keeps its cached size and content regardless), `--attr-timeout 0`, `--direct-io` (no exe launches at all, image loading needs the cache), `Get-Item`/listing/hashing before launching, an Explorer `SHChangeNotify` helper, WinFsp's `KeepFileCache`/`FlushOnCleanup` (they only act on close). Serving SMB instead was rejected: the Windows 10 client only talks to port 445, which needs root.

## How the copy stays current

- Linux: `stampWrite` writes an md5 of every served file's path, size and mtime to `stamp.txt` next to `setup.txt`, recomputed when `inotifywait` reports a change (about 250ms after a rebuild) plus every 30s as a safety net. It's fixed length so a stale cached size can't cut it short. Gotchas found testing it:
  - `inotifywait -m -r` keeps running with no watches once a watched root is deleted (a clean build). The loop checks the roots after every batch and restarts. While a served directory is missing it restarts every second, because only looking finds it again.
  - Leaving a `while read` over `< <(inotifywait ...)` doesn't stop inotifywait, so every restart leaked one. It's opened with `exec {fd}< <(exec inotifywait ...)` so `$!` is inotifywait itself, killed on restart and from a TERM/INT trap.
- Windows still polls `stamp.txt` once a second (one HTTP request for 33 bytes). Pushing to Windows needs a listener and a firewall rule there. Long-polling needs a server that holds requests open, which `rclone serve http` can't. Both were rejected as not worth it.
- Windows: the hidden helper (`ps_helper`) polls `stamp.txt` every second. Once it changed and held still for one poll, it runs `Sync-Copy` (`ps_sync`, shared with the setup): `rclone sync remote: staging`, then `rclone sync staging mirror --backup-dir old`. `--backup-dir` moves a replaced file aside, which Windows allows even while it's loaded (running exe, dll in use, Explorer's icon load). rclone moves it aside *before* copying the new one. Syncing straight from the remote left the file missing for the whole download; through staging the gap is a local copy (about 50ms for 30MB). Moved copies are deleted once nothing holds them.
- The setup URL token is persisted like the password (`secretRead` in the state dir), so after an `rclone-serve` restart the helper's stamp URL still works and it resumes by itself. A build made while the server was down lands about 4s after it's back.
- Both rclone servers on Linux run with `--dir-cache-time 1s`. The default 5m directory cache of `rclone serve` reported the old mtime of a replaced file, and a sync then copied nothing.
- With UAC an elevated shell has its own drive letters (a separate logon session). A `subst` made there is invisible to Explorer and to anything started normally. The user pasted `iex` into an admin PowerShell out of habit, and X: never showed up for their programs. Setup now refuses when elevated and `EnableLUA` is on, nothing in it needs admin. Dead end: a global drive (`DefineDosDevice` with `Global\X:`) is access denied even for an admin holding `SeCreateGlobalPrivilege`, only SYSTEM gets it.
- The setup's rerun path: it stops helpers of this remote, found by decoding the `-EncodedCommand` of every powershell and matching the `$remote = '<remote>';` prefix the helper vars start with, plus `helper.pid` in the body. That's because the copy's folder moved between versions, and the first version's leftover helper wasn't found through `helper.pid` in the new root. `Win32_Process.CommandLine` of processes started with `Start-Process` ends in a space, so trim before taking the last token. It also kills `rclone mount <remote>:` processes (`--rw` and pre-mirror setups) and drops a `subst` of the letter whose target ends in `\rclone-serve\<remote>\mirror`, wherever that is. A mapping whose folder was deleted fails `Test-Path` but still takes the letter, so the letter is also checked in `subst` output. Anything else on the letter is an error.
- No residue is a user requirement. The copy lives in `%TEMP%`, every setup deletes the whole `<remote>` folder before copying, and the watchdog exit deletes it too. Only files something still holds survive, until the next run. Nothing deletes it on reboot or logoff, because that would need registering something on Windows. Instead the setup prints a removal one-liner.
- Windows' own temp cleanup may delete copy files by age, and rclone preserves Linux mtimes, so an old dll looks old. The helper resyncs every 5 minutes even when the stamp didn't change.
- The setup ends with `Start-Process explorer.exe` on the drive, or on the served folder when there's only one. That's harmless now: Explorer holding a file no longer blocks rebuilds.
- With `--watchdog` the helper drops the `subst`, deletes the copy and exits once the stamp has been unreachable that long.

## --rw mount gotchas

- WinFsp turns rclone's default `--file-perms 0666` into an ACL without execute. Running an exe from the drive then fails with "Access is denied". The mount passes `--file-perms 0777 --dir-perms 0777`.
- `Start-Process -PassThru` on `rclone mount --network-mode` returns the real mount process, there is no fork. The `--rw` watchdog relies on that PID. It is the same helper as the copy, started only with `--watchdog`, with `$mount` set: it skips syncing, ends when the mount dies, and on timeout stops the mount instead of dropping the `subst`. It polls `stamp.txt` like the copy does, measured dropping 8-9s after a `--watchdog 8` server stopped, in both modes.
- The mount keeps the held-file staleness above. `--help` says so.

## Script gotchas

- `ps_sync` and `ps_helper` are literal PowerShell in quoted bash heredocs (`read -r -d ''`), pasted into PowerShell `@' '@` here-strings. The closing `'@` has to stay at column 0. Their values come from a `$vars` prefix that the setup builds with `-f`.
- The mode specific part of the setup is built into `mode_block` before the main heredoc. A heredoc inside `$( )` inside another heredoc is fragile.
- Ctrl+C stops the whole process group, which runs the trap that kills the http server and the stamp loop. A TERM to the script's PID waits for the foreground `rclone serve` and leaves everything running.

## Testing against a real Windows machine

- The sandbox shares the host's LAN, but it has no mDNS resolver and Windows didn't answer mDNS/LLMNR/NetBIOS from it. Find the machine by checking which LAN neighbours have port 22 open and matching the `OpenSSH_for_Windows` banner (`ssh -v`).
- For temporary access, add an `expiry-time="...Z"` key to `C:\ProgramData\ssh\administrators_authorized_keys`. sshd uses that file instead of `~\.ssh` for admin accounts, and it has to be restricted to Administrators (`*S-1-5-32-544`) and SYSTEM (`*S-1-5-18`).
- The default ssh shell is cmd, and quoting PowerShell through it breaks. Send scripts as `powershell -EncodedCommand <base64 of UTF-16LE>` instead. `scp` failed (no sftp subsystem); pull binaries as base64 through stdout.
- Windows sshd kills everything a session started when it disconnects, helpers included. Run setup and observation in one ssh session. A desktop PowerShell `iex` doesn't have this problem. ssh sessions can't see the user's drive letters or Explorer, and that's fine for testing: the held-file case reproduces with `LoadLibraryExW`.
- The user's own `rclone-serve` may be holding 2022/2023 on the shared host network, and other ports are closed in the host firewall. Run the real script with `--port 2122 --setup-port 2123 --bind 127.0.0.1 --host 127.0.0.1 --remote rstest --drive Q`, and hand both ports to Windows with `ssh -R`. The setup only touches its own remote, drive and `%TEMP%\rclone-serve\<remote>`.
- To test staleness: Windows runs the exe and prints its output, while Linux replaces it partway through with a different exe (temp file plus `mv`, like a build). `whoami.exe` and `hostname.exe` from System32 work as the two builds. Pad both to the same size with `truncate`: user builds often keep the exact size. Don't touch the file in the loop in any other way (`Get-Item`, hashing), that masked the problem in the first round of tests.
- The user's clipboard only goes from Linux to Windows. To get output from their desktop session, have their PowerShell write to a file under `$HOME` and read it over ssh.
- The admin ssh session can't stand in for a normal user session to test the elevation check. `runas /trustlevel:0x20000` gives a restricted token where WMI and `subst` are access denied, unlike a real medium one. Test the refusal elevated as is, and test the rest by fetching `setup.txt` and removing the check line with `-replace` before `Invoke-Expression`.
- In test PowerShell, `Select-Object -First n` on the setup's output stops the pipeline and aborts the setup. `(try { } catch { })` isn't an expression in PowerShell 5.
- Output of a PowerShell over ssh only arrives when it exits (CLIXML), so Linux can't wait for a "ready" line from Windows. Time the Linux side with fixed sleeps and let Windows watch for long enough. `helper.pid` appears about a second after the setup returns, so wait before reading it.
- `rclone serve sftp` waits for open client connections before exiting on INT. Wait for the port to be free before starting the next test server.
- Don't `pkill -f` a pattern that also appears in your own test command line, it kills the test. Stop a test server with `kill -INT -- -<pgid>` of the listener from `ss -ltnp`. Start it with `setsid` so it has its own group.
