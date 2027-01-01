# nyx clanker reference

nyx is a NixOS flake: host and user configurations (`nixos/`), wrapped packages (`overrides/`), scripts (`scripts/`), project templates (`templates/`) and CI automation (`_nyx/`, `.github/workflows`). The root `README.md` is the user's own overview of the layout and conventions, read it for those.

## Subtleties

- The search tools honor the root `.ignore`, which hides `.ssm/`. A plain grep or glob silently skips everything under `templates/ssm/.ssm`. Search it with `rg --no-ignore --hidden`, or grep the output of `jj file list`.
- The repo is inverse ignore, every directory has a `.gitignore` listing its files. A new file that isn't un-ignored is invisible to jj, to the flake and to your clanker change. Check `jj status` shows it. Four clanker READMEs were lost from history this way.
- `clanker-ref/` is un-ignored with a `*.md` glob in the root `.gitignore` and in the ssm template's `.gitignore.mo`. Only markdown ends up tracked.
- The root `AGENTS.md` and `.jj.toml` are symlinks into `templates/ssm/.ssm/`. Editing them edits the template that `ssm init` copies into new projects.
- `{{! ... }}` in the `.mo` templates is a mustache comment, it doesn't reach the rendered file.
- Disclosure used to be comment markers (`THIS WAS WRITTEN BY A CLANKER`, `CLANKER START/END/ASSISTED/EDITED`, `AI-assisted:`). They were removed in one clanker change, its diff is the record of what was marked. Don't add new ones. Ssm projects generated before that still carry them.
- `ssm` takes the templates from where the script really is (`ssm_dir`) and the project from the working directory (`ssm_root`). One `ssm` in `PATH` leading into the checkout serves every project, a project's own `.ssm/ssm` still works. The rendered root files (`AGENTS.md`, `.jj.toml`, ...) stay copies in the project because the sandbox can't see nyx, `ssm sync` refreshes them. Symlinking them into nyx was rejected for that reason. The root `ssm` launcher is the user's, git-ignored.
- `ssm_dir` must come from the resolved script, not its resolved directory. A symlink to the script otherwise makes the symlink's directory the template. `update` must only ever replace `$PWD/.ssm`, anything else is the checkout's template.
- `ssm` runs on the host, not in the sandbox. Its run script has `host_steps` and `sandbox_steps` (`templates/ssm/.ssm/ssm`, `run.sh.mo`). Only the critical parts go into the sandbox: project inits and anything else that runs other programs or scripts while obtaining a project. Things that need host access (tokens, signing keys, the LAN) can be real host steps.
- Host keys (`nyx.nixos.hosts.<host>.keys`) are `pub` plus the age encrypted `prv.age`, nothing else. A private key is checked by deriving its public key (`ssh-keygen -y -P "" -f`) and comparing type and body with `keys.pub`, in `scripts/nyx/nyx`. A `prv.sha256` of the key file used to exist and was dropped on purpose: it published something derived from the secret for no gain, and the file hash also covers the comment and the random check bytes, so the same key re-saved stopped matching.
- Open design thread the user wants brought up again: how the sandbox's terminal reaches the host (images, rich notifications, Rex or WezTerm as session manager, no escapes to Ghostty). Raise [workspace.md](workspace.md) whenever a task touches that area.
- Open issue the user wants solved properly later: IDA has no document portal, only a bound work directory (`overridesOpts.workDir`), a stopgap. Bring it up when a task touches ida-pro, the portal or an xdg-desktop-portal bump. What blocks it and what a solution has to cover is in [overrides/ida-pro.md](overrides/ida-pro.md) under nixpak.
- Open design thread to bring up when a task touches installing, disko or host secrets: self installing host images, see [nixos/install-images.md](nixos/install-images.md).
- There is no python in the sandbox. `nix run --inputs-from . nixpkgs#python3` works.

## File Index

- [workspace.md](workspace.md): open design thread on the sandbox's terminal boundary, what is wanted and settled, the options (Rex, WezTerm mux, host Zellij, relay) and what is still to verify
- [jj-config.md](jj-config.md): where a project's jj config lives (`.jj.toml`, `.jj/local.toml`, jj's own repo config in the home), how it is loaded, why not the repo config
- [nixos/efsp.md](nixos/efsp.md): partial preservation, how it rides on the preservation module, the generation links, partial mounts nested in preserved directories, moving existing content into a partial directory
- [nixos/install-images.md](nixos/install-images.md): open design thread on self installing host ISOs and nixos-anywhere, what is wanted, what blocks it today
- [nixos/mistyriver.md](nixos/mistyriver.md): the G14 laptop, where asusd keeps its settings and why they are preserved, the stray nvidia backlight, brightness keys, how temporary ssh was done
- [nixos/syncthing.md](nixos/syncthing.md): synced folders as channels, why the options are at flake level, who gets keepass, the planned music folder, LAN only and the GUI socket, testing in VMs
- [scripts/sbx-shell.md](scripts/sbx-shell.md): the sandbox's terms, mount and cover semantics, what is exposed inside, nix-develop, the flake's `sbxShell` description and its approval, unwrapping the secrets key and trust, context config with the filtered wayland socket and gpu, terminal images through zellij, hazards
- [scripts/jj-push.md](scripts/jj-push.md): first push of a new project, how the bookmark and its tracking come to exist, rejected alternatives, testing outside a sandbox
- [scripts/moonlight-serve.md](scripts/moonlight-serve.md): how a windows machine gets sunshine and is paired without typing a pin, the sunshine api facts it relies on, testing both halves without windows, what is still unverified
- [scripts/nyxos.md](scripts/nyxos.md): rebuild and deploy command, why build and activation are split, rom and deploy-rs quirks, where deploys come from
- [scripts/repo-init.md](scripts/repo-init.md): forgejo repo plus github push mirror, why an ssh mirror with a deploy key, forgejo gotchas (ssh in PATH, LTS api), testing against a mock
- [templates/ssm-subproject-templates.md](templates/ssm-subproject-templates.md): what a subproject template type ships, lockfiles and the devshell, testing one without the tui
- [templates/ssm-rclone-serve.md](templates/ssm-rclone-serve.md): why windows gets a synced local copy instead of a mount (winfsp keeps held files stale) and the dead ends, how the stamp/staging/backup-dir sync works, --rw mount gotchas, testing against a real windows machine over ssh
- [templates/ssm-secrets.md](templates/ssm-secrets.md): project secrets with SecretSpec, the layout and key naming convention, why sops was dropped, refresh/rotate/rm details, testing without the tui
- [overrides/hyprland.md](overrides/hyprland.md): host versus user split for desktops, the uwsm launch chain, NYX_HYPR_PATH, config generation, click-through overlays
- [overrides/transparency.md](overrides/transparency.md): what makes nvim and opencode see-through in ghostty, why a rebuild seemed to have no effect, the rejected per program approach
- [overrides/opencode.md](overrides/opencode.md): how the wrapper carries the configuration, where agents and tui plugins go, testing one without a rebuild, where the claude agent model list comes from
- [overrides/neovim.md](overrides/neovim.md): what the editor override carries versus what a project provides, lua-language-server setup
- [overrides/neovim-draw.md](overrides/neovim-draw.md): draw mode, why the text is the only state, how shapes and attachments are parsed, routing, testing mouse input without a screen
- [overrides/neovim-jj.md](overrides/neovim-jj.md): `:jj show` (the review buffer and how its window splits and folds back, why jj writes the trees through `--tool`, what keeps the session out of it) `:jj squash` of a line selection and `:jj who`, testing
- [overrides/yazi.md](overrides/yazi.md): what a plugin can do about splits, why the panes plugin is our own, background work without a task, testing from the working tree
- [overrides/ida-pro.md](overrides/ida-pro.md): building IDA from the BitRock installer in the nix sandbox, bundled Qt, keygen guard, why nixpak gets the unwrapped package, python/theme/startup defaults in the registry, the bundled Diaphora, SigMaker and PyClassInformer plugins, accepting the EULA for a headless test
- [overrides/nixpak.md](overrides/nixpak.md): conventions of the nixpak sandboxed overrides, the document portal ordering, obs-studio and moonlight-stream notes
