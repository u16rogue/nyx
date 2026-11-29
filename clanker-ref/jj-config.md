# jj config layers of a project

Three places, and only two of them are in the project.

- `.jj.toml`: tracked, the ssm template's revsets and aliases. Shared by every project, nothing personal.
- `.jj/local.toml`: untracked (`.jj` never is), what `git config` would hold: user, email, signing, a per project `trunk()`. Written by `ssm init` (`addJjConfigStep`), read by `jj-push` on the host.
- jj's own repo config (`jj config set --repo`): since jj 0.38 it is not in `.jj`. It is `~/.config/jj/repos/<id>/config.toml`, `.jj/repo/config-id` only holds the id. Same for workspace config (`.jj/workspace-config-id`). In a sandbox that home is the context's `fs-root`, so it is gone when the context is collected, and the host's jj has a separate one. Don't put anything there.

## How the first two are loaded

The devshell `shellHook` (root `flake.nix`, `templates/ssm/.ssm/flake.nix.mo`) appends both to `JJ_CONFIG`. Consequences:

- They are user layer config. Whatever is left in the real repo config overrides `.jj/local.toml`.
- Only inside the devshell. `jj-push` builds its own config and reads the four identity keys as plain values.
- jj ignores a `JJ_CONFIG` path that doesn't exist, even with a missing parent directory. That is why the hook is one line that adds both files without checking for them: a repo initialised after entering still gets them.
- `ssm sync` leaves a project's `flake.nix` alone, so a change to the hook in `flake.nix.mo` only reaches existing projects through a one off script (they were in `.nyx-sbx/share`, untracked).
- `jj config set --user` can't pick a file when `JJ_CONFIG` has several. With `JJ_CONFIG` set to the one file it writes there and creates it, `ssm init` does that.

## jj behaviors found on the way (0.47)

- A missing `~/.config/jj/repos/<id>` is recreated empty with a warning, the repo stays usable.
- `jj config get signing.backend` answers `none` when nothing sets it. To know whether a file sets a key, ask `jj config list --user <key>` first.
- `.jj/repo/config.toml` is the legacy location, newer versions ignore it. Don't reuse that name.

## Rejected

- Symlinking `~/.config/jj/repos/<id>` into `.jj` on sandbox entry: keeps `jj config set --repo` working, but it has to be redone on every entry, depends on the path check in `metadata.binpb` and doesn't cover the host.
- Putting identity into `.jj.toml`: it is the shared template and tracked.

## Not covered

A secondary jj workspace has its own `.jj` without the file, `$PWD/.jj/local.toml` doesn't exist there.
