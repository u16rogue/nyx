# sbx-shell

Bubblewrap sandbox with persistent per-context state. Everything is in `scripts/sbx-shell/sbx-shell`, `sbx-shell help` lists the commands. This file only has what the help and a quick read don't give you.

## Terms

- Context: `$NYX_SBX_SHELL_DIR/<context-id>` (default `$HOME/.nyx/sbx-shell`). Holds `fs-root/`, `refs/`, `mount/{ro,rw,o}/`, `overlay/`, `cover/`, `enter`.
- Ctxlink: `$PWD/.nyx-sbx/ptr`, a symlink to the context. It is the authoritative reference, deleting `ptr` releases the directory.
- Backlink: `<context>/refs/<directory-id>/ptr`, a symlink back to the working directory. Only gc uses it.
- Directory ID: md5 of the `pwd -P` path. `init '?'` uses it as the context ID.
- Both link containers are real directories with a symlink named `ptr` inside. An older layout used direct symlinks, there is no migration code.

## Not obvious

- Nothing is mounted by default, not even the project. `madd . rw .` after `init`.
- `/` inside is a read-write bind of `<context>/fs-root`, so everything outside `/run`, `/tmp` and the explicit mounts persists and is shared by every directory on that context. Home is `fs-root/$HOME`.
- `madd` mode `o` is not a cover. It is an OverlayFS mount with the host directory as lower and `<context>/overlay/<md5>/{upper,work}`, so writes stay in the context.
- A cover (`mcover`) is a plain bind of `<context>/cover/<md5>/upper` over the target, so host content is hidden, not layered. An existing target needs `--force` (hide) or `--move` (move its entries in). A cover wins over a `madd` at the same path. `scan-coverables` lists directories with no repo files as candidates.
- Selectors differ: `madd` takes an ID or `.`, `mcover` and `scan-coverables` take an ID or a ctxlink path. A bare name matching the ID charset is read as an ID, write `./name` for a directory.
- `$PWD/.nyx-sbx` gets a tmpfs over it after all mounts, which hides `ptr`. tmpfs rather than ro-bind so `path:.` flake evaluation can't copy context metadata into the store. Only the entering directory's `.nyx-sbx` is masked.
- Over that tmpfs, in every mode: `.nyx-sbx/share/` is bound read-write (the host/sandbox exchange directory AGENTS.md relies on) and `.nyx-sbx/dev-hook.sh` read-only (so git inside doesn't report it deleted). A symlink at either is a hard error.
- The environment is cleared. Only `USER HOME SHELL TERM COLORTERM LANG LC_ALL LC_CTYPE NIX_CONFIG PATH` survive, plus `NYX_SBX_ID=<context id>`. `PATH` is a fixed list of profile directories, not the host's.
- `/nix` is bound read-only as a whole, the daemon socket with it. The store can't be written directly, but `nix build`, `nix shell` and `nix run` work inside through the daemon as an untrusted client.
- There is no `/sys` in the sandbox. `/run/wrappers/bin` is bound when present.
- Arguments after the first `--` go to `$SHELL`, they are not run as a command. `SHELL` is taken as is, so under a host `nix develop` it is bash.

## nix-develop

- Needs `flake.nix` in `$PWD` and an existing project or ancestor mount. It reports an error rather than registering a mount.
- The flake is evaluated in a bwrap of its own with the arguments of the sandbox about to be entered (`prepareDevEnvironment`), not on the host. On the host a flake the sandbox wrote ran with the user's permissions: an input `path:/home/<user>/.ssh` was copied into the world readable store, fetches used the ssh-agent, and an evaluator bug was code execution as the user. The eval cache, fetcher cache and accepted flake config are therefore the context's (`fs-root/$HOME`), and private inputs need credentials inside the sandbox.
- The roots directory is bound into that bwrap at its host path. The daemon registers the profile link as an indirect root by the path the client names, a different path inside would dangle on the host. This leaves empty mountpoint directories under `fs-root/$HOME/.nyx`. When testing nested inside a sandbox, put `NYX_SBX_SHELL_DIR` somewhere with the same path on the host (`.nyx-sbx/share`), otherwise `nix-store -q --roots` reports the root as stale.
- `--ro-bind-data` drains its descriptor, one herestring fd can't feed two bwrap runs. The passwd and group files are kept as text and opened per run, for the entered sandbox last.
- The daemon socket was audited (2026-12, nix 2.35.6): forged imports, restricted settings, `__noChroot`, impure host deps, repair and setuid outputs are all refused for the untrusted client. What stays: an unknown daemon bug is root, the sandbox can gc or delete unreferenced paths and fill the disk, the whole store is readable. Fixed-output builds, like the sandbox itself (`--share-net`), reach the host's loopback and abstract sockets.
- GC roots are at `<context>/refs/<directory-id>/nix-develop/<fragment-id>/devshell`, so they go away with the backlink. gc also prunes generations older than the current one.
- Order inside the sandbox, all of it one script mounted at `/run/nyx-sbx-init` (was `/run/nyx-dev-environment`): source the dev environment (runs the flake `shellHook`), restore `SHELL`, default `NIX_FRAGMENT`, export `AGE_IDENTITY`, source `.nyx-sbx/dev-hook.sh`. Then the stub execs the shell. A failing hook aborts entry. Hooks get the shell args.
- Extra packages come from a flake devshell fragment. A `packages.list` mechanism existed once and is gone.
- The hook templates (`templates/dev/.nyx-sbx/dev-hook.sh`, `templates/ssm/.ssm/.nyx-sbx/dev-hook.sh`) start Zellij with `.nyx-sbx/share/zellij.kdl` when there are no shell args.
- `scripts/nix-develop/nix-develop` execs `sbx-shell nix-develop` and falls back to plain `nix develop`.

## Secrets

For projects, not for nyx itself (that is ragenix in `nixos/`). The secrets are SecretSpec's (`secretspec.toml`, age stores in `secrets/`), and secretspec runs inside the sandbox. sbx-shell's only part is unwrapping the user's age key on the host and handing it in (`secretKeyPrepare`). See [templates/ssm-secrets.md](../templates/ssm-secrets.md) for the project side and the history of the design.

- Convention, nothing else is read: `secrets/keys/gpg_<fingerprint>` (an age key gpg-encrypted to that key) and `secrets/keys/pass_<name>` (`age -p`). Yours is a `gpg_` file whose fingerprint has a secret key in the keyring (`gpg --list-secret-keys`, no prompt), else the `pass_` file `NYX_SECRETS_KEY` names or the user picks from a list. Only with `secretspec.toml` in `$PWD`, only in `nix-develop`.
- The key enters the sandbox on purpose: the user accepted that a compromised sandbox reads the secrets anyway. Mounted read-only at `/run/nyx-sbx-age-key` via an unlinked tmpfs file and `--ro-bind-data`, `SOPS_AGE_KEY_FILE` points at it, the init script exports `AGE_IDENTITY` (what secretspec's age provider reads). Never `--setenv` with the key, bwrap's args are in the process list and in `<context>/enter`.
- Replay hazard: the sandbox can write `secrets/keys`, so a `gpg_<yourfpr>` file can be any message encrypted to the user. Two guards: the plaintext must be exactly one `AGE-SECRET-KEY-1...` line plus comments, and only that line crosses. And trust: the file's sha256 (content read once, hashed and unwrapped from the same bytes) is kept in `<context>/trust/secret-keys`, untrusted files are unwrapped and then shown by public key and the rosters listing it, then asked. Without a tty an untrusted file is skipped. Another project's valid age key passes the shape check, only the trust prompt stops it. Displayed sandbox text goes through `textPrintable`.
- gpg writes warnings to stderr on success (eg. `unsafe permissions on homedir`), so only its exit status decides. Taking any stderr as failure hid a working key on the first real use. When one of your keys fails, sbx-shell waits for enter before going on, the dev-hook's zellij would clear the reason away.
- `sbx-shell trust [list|rm <hash>]` manages that store. It's meant to grow into issue #60 (`pre-enter.sh` hashes in the same `<context>/trust/`).
- The secrets themselves are loaded by the init script too, right after `AGE_IDENTITY`: `eval` of `secretspec export --format shell` (quoted `export` lines, `as_path` files stay in the sandbox's `/tmp`). Not in the dev-hook: the user rejected that, nix-develop sets up the dev environment for every project, with or without a hook or zellij. An earlier version wrapped zellij in `secretspec run` from the ssm hook, the hook is back to the template default. A missing secret fails the whole export, it warns and waits for enter.
- The built script runs under `writeShellApplication`, so errexit and nounset are on, unlike a plain `bash sbx-shell`. A `grep -v` that leaves nothing or a `read` at EOF ends the script: guard them with `|| x=""`. That bit `trust rm` once.
- Testing works from inside a sandbox: build the package (`callPackage scripts/sbx-shell/package.nix`), point `NYX_SBX_SHELL_DIR` at a temp directory, unset `NYX_SBX_ID`, `init` and `madd . rw .` a temp project with a minimal flake (`git add -f` it, the temp `.gitignore` ignores everything), and drive the prompts through `script -qec` (util-linux). A throwaway `GNUPGHOME` with `gpg --quick-gen-key` (empty passphrase) covers `gpg_`, a second empty one forces the `pass_` path. The passphrase is asked before the trust prompt. Scripts passed after `--` must live inside the mounted project.

## Session bus

- Why a bus at all: opencode's terminal notification (OSC 9) comes out of Zellij inside tmux stripped, a bare "session done" with no details and no actions. Getting the rich one through the terminal needed a dangerous tmux/Ghostty option that hands sandbox escapes to the host terminal, a sandbox escape route, so the user rejected it. The filtered bus keeps notifications rich. Same stance for any other escape passthrough.
- Each sandbox gets its own `xdg-dbus-proxy` at `/run/nyx-sbx-bus`. The `bus_rules` array only allows showing a notification on `org.freedesktop.Notifications`.
- Only set up when the host `DBUS_SESSION_BUS_ADDRESS` starts with `unix:` and `XDG_RUNTIME_DIR` is a directory. If the proxy doesn't signal within 5 seconds the sandbox continues without a bus.
- The proxy's lifetime is tied to an fd the sandbox inherits, it exits with the last sandboxed process.

## Terminal images

The decisions and the options going forward are in [../workspace.md](../workspace.md). These are the facts underneath.

- The layering is intended: host tmux manages contexts (one pane per sandbox), the sandbox has a single entry shell and the dev hook's Zellij is the session inside it (`zellij.kdl` tabs for editor, shell, agent). Every ssm project ships the same layout. Don't propose dropping either layer.
- Host tmux happens to parse and redraw sandbox output, but the user doesn't want it to be the security boundary: the sandbox is also run straight from Ghostty. Anything that has to hold must hold without tmux, so in sbx-shell or Ghostty's own config. `allow-passthrough` is rejected anyway, it forwards raw sandbox sequences to Ghostty. The inner Zellij is no filter, anything in the sandbox can write to the outer tty (`/proc/1/fd/1`).
- Sandbox clipboard writes (OSC 52, `set-clipboard on` in `overrides/tmux/tmux.conf`) are accepted on purpose, the user yanks code out of the sandbox. Don't propose turning them off.
- So kitty graphics don't get out. Zellij (0.45+) draws them only if its attached terminal answers its startup probe, and tmux doesn't (`TERM=tmux-256color` on the sandbox's pid 1). Ghostty itself draws them fine. Sixel is no way around it, Ghostty has none.
- Zellij 0.46.1 refuses Unicode placeholders (`U=1`) and shared memory (`t=s`), direct, file and temp file transmissions work. yazi under Zellij uses direct placement (`KgpOld`).
- Your own tool shell has no tty. To test, write the sequences into a pane's `/dev/pts/N` (find it via `/proc/*/fd/1`) with `q=2` so no reply lands in that pane's input. Zellij's log is under `$TMPDIR/zellij-<uid>/zellij-log/`, it says nothing about graphics.

## Hazards

- gc takes no lock and doesn't check for running sandboxes before removing a context.
- `<context>/enter` is rewritten on every entry and embeds fd numbers, simultaneous entries into one context share it.
- A context with a missing `refs/` is kept with a warning, one with an empty `refs/` is deleted. A `.nyx-sbx` without `ptr` counts as stale.
- `madd` refuses `/`, top-level directories, `/home/*`, account homes, the store and anything inside a `.nyx-sbx`. Registrations are validated again on entry, a changed symlink target aborts.

## Tests

There are none. Two old test scripts sat git-ignored next to the script, went stale and were deleted. Throwaway test files go in a temporary directory or `.nyx-sbx/share`, not into the source tree.
