# rclone-serve

`templates/ssm/.ssm/scripts/rclone-serve` serves directories over sftp/webdav and prints an `irm | iex` line. The setup script it serves installs rclone and WinFsp on Windows, configures the remote, then mounts it.

## Windows side gotchas

- WinFsp turns rclone's default `--file-perms 0666` into an ACL without execute. Running an exe from the drive then fails with "Access is denied". The mount passes `--file-perms 0777 --dir-perms 0777`.
- `Start-Process -PassThru` on `rclone mount --network-mode` returns the real mount process, there is no fork. The watchdog relies on that PID.
- The setup kills any `rclone.exe` whose command line matches `*mount <remote>:*` before mounting, so a rerun picks up new flags. Old watchdogs exit on their own because their PID is gone.
- Without `--watchdog` a mount survives `rclone-serve` going down and resumes when it comes back, but only if the password is the same. It is persisted under `XDG_STATE_HOME`, and the sandbox has a different one from the host, so a host-side mount can't reconnect to a sandbox-side server.
- A file that went through rclone's VFS cache (`--vfs-cache-mode full` or `writes`) keeps its cached size and content after the server side changed. A rebuilt exe or dll keeps running the old build until the remount, even running or just reading it once before the rebuild is enough. With `off` and nothing else touching the file, the new build runs on the next launch (measured on winslp, launching every 3s). The read only default mounts with `off`, `--rw` keeps `full` because writes need the cache, so it still has the problem.
- `off` is not the whole story. On the user's desktop the old build still ran after a rebuild until an Explorer refresh. Unresolved, the user was going to retest after a reboot. What is known:
  - While any handle opened before the rebuild stays open (simulated with `[IO.File]::Open` with share `ReadWrite, Delete`), launches read through it, and it still points at the old file. Launches failed or hung, and stayed broken even after swapping the original back. Builds can keep the exact same size (the user's `host.exe` did), so Windows has nothing to notice.
  - Didn't help with a held handle: `--direct-io` (no exe launches at all, image loading needs the cache), `--attr-timeout 0`, `Get-Item` on the exe before each launch.
  - A logger in the user's session running `Get-Item` plus `Get-FileHash` on the exe every second made the rebuild show up within 2s. The cause on the desktop isn't pinned down. Next step if it comes back: mount with `-vv --log-file` in the user's session and read which handles are open on the exe when the old build runs.
- Dead ends for that staleness, all measured: `--attr-timeout 0`, `writes` instead of `full`, listing the folder before running, and an Explorer refresh helper (`SHChangeNotify` on changed folders). The helper was dropped: the user runs the exe or reloads the dll by path, Explorer isn't involved. Explorer does still need F5 to show changes, because rclone's `cmd/cmount` never calls WinFsp's notify and the sftp backend has no ChangeNotify.
- The watchdog polls every 5s with a 1.5s connect timeout. The NixOS firewall drops packets to a closed port instead of refusing them, so a cycle is about 6.5s and the unmount lands up to about 13s after the timeout.
- The watchdog body is a literal PowerShell here-string, so its closing `'@` has to stay at column 0 in the bash heredoc.

## Testing against a real Windows machine

- The sandbox shares the host's LAN, but it has no mDNS resolver and Windows didn't answer mDNS/LLMNR/NetBIOS from it. Find the machine by checking which LAN neighbours have port 22 open and matching the `OpenSSH_for_Windows` banner (`ssh -v`).
- For temporary access, add an `expiry-time="...Z"` key to `C:\ProgramData\ssh\administrators_authorized_keys`. sshd uses that file instead of `~\.ssh` for admin accounts, and it has to be restricted to Administrators (`*S-1-5-32-544`) and SYSTEM (`*S-1-5-18`).
- The default ssh shell is cmd, and quoting PowerShell through it breaks. Send scripts as `powershell -EncodedCommand <base64 of UTF-16LE>` instead. `scp` failed (no sftp subsystem); pull binaries as base64 through stdout.
- Windows sshd kills everything a session started when it disconnects, mount and watchdog included. Run setup and observation in one ssh session. A desktop PowerShell `iex` doesn't have this problem.
- The user's own `rclone-serve` may be holding 2022/2023 on the shared host network, and other ports are closed in the host firewall. Run the test server on other ports bound to `127.0.0.1` and hand them to Windows with `ssh -R 2122:127.0.0.1:2122`, then mount `127.0.0.1:2122` there. Use `--remote`/`--drive` other than `linux-dev`/X: so the user's mount and config stay untouched. The setup's remount only kills mounts of its own remote.
- To test staleness: Windows runs the exe and prints its output, while Linux replaces it partway through with a different exe (temp file plus `mv`, like a build). Two System32 exes with different output and size (`whoami`, `hostname`) work as the two builds. Don't touch the file in the loop in any other way (`Get-Item`, hashing). That masked the problem in the first round of tests.
- The user's clipboard only goes from Linux to Windows. To get output from their desktop session, have their PowerShell write to a file under `$HOME` and read it over ssh. ssh sessions can't see their drive letters.
- Don't `pkill -f` a pattern that also appears in your own test command line, it kills the test. Stop test servers by PID, and look up the PID of the listener (`ss -ltnp`). Killing the script's PID leaves the rclone it started through `nix shell` running.
