# rclone-serve

`templates/ssm/.ssm/scripts/rclone-serve` serves directories over sftp/webdav and prints an `irm | iex` line. The setup script it serves installs rclone and WinFsp on Windows, configures the remote, then mounts it.

## Windows side gotchas

- WinFsp turns rclone's default `--file-perms 0666` into an ACL without execute. Running an exe from the drive then fails with "Access is denied". The mount passes `--file-perms 0777 --dir-perms 0777`.
- `Start-Process -PassThru` on `rclone mount --network-mode` returns the real mount process, there is no fork. The watchdog relies on that PID.
- The setup kills any `rclone.exe` whose command line matches `*mount <remote>:*` before mounting, so a rerun picks up new flags. Old watchdogs exit on their own because their PID is gone.
- Without `--watchdog` a mount survives `rclone-serve` going down and resumes when it comes back, but only if the password is the same. It is persisted under `XDG_STATE_HOME`, and the sandbox has a different one from the host, so a host-side mount can't reconnect to a sandbox-side server.
- The watchdog polls every 5s with a 1.5s connect timeout. The NixOS firewall drops packets to a closed port instead of refusing them, so a cycle is about 6.5s and the unmount lands up to about 13s after the timeout.
- The watchdog body is a literal PowerShell here-string, so its closing `'@` has to stay at column 0 in the bash heredoc.

## Testing against a real Windows machine

- The sandbox shares the host's LAN, but it has no mDNS resolver and Windows didn't answer mDNS/LLMNR/NetBIOS from it. Find the machine by checking which LAN neighbours have port 22 open and matching the `OpenSSH_for_Windows` banner (`ssh -v`).
- For temporary access, add an `expiry-time="...Z"` key to `C:\ProgramData\ssh\administrators_authorized_keys`. sshd uses that file instead of `~\.ssh` for admin accounts, and it has to be restricted to Administrators (`*S-1-5-32-544`) and SYSTEM (`*S-1-5-18`).
- The default ssh shell is cmd, and quoting PowerShell through it breaks. Send scripts as `powershell -EncodedCommand <base64 of UTF-16LE>` instead. `scp` failed (no sftp subsystem); pull binaries as base64 through stdout.
- Windows sshd kills everything a session started when it disconnects, mount and watchdog included. Run setup and observation in one ssh session. A desktop PowerShell `iex` doesn't have this problem.
- Don't `pkill -f` a pattern that also appears in your own test command line.
