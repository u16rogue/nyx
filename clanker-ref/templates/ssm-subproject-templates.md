# ssm subproject templates

A template type is a directory in `templates/ssm/.ssm/templates/`, picked up by name (`loadSubprojectTemplateTypes` in `templates/ssm/.ssm/ssm`). Nothing else registers it. `zig` and `rust` are the reference for a compiled language with a lockfile.

## What a type ships

- `_ssm.sh`: optional, sourced by ssm. Declares `ssm_tpl_covers` and the flake additions, defines the `scaffold`, `stage` and `finalize` hooks. Not rendered into the project.
- `.gitignore.mo`: the subproject's inverse ignore. Without it one is generated per directory from the template's entries.
- `do.mo` (executable): the same commands for every type, `run`, `run-release`, `build`, `build-release`, `test`, `check`, `lock`, `dev`. One without an equivalent dies through `none`. `package.nix` builds with `bash ./do build-release`.
- `package.nix.mo`, `shell.nix.mo`: the root flake calls both with `callPackage`. The devshell frags are `mkShellNoCC` with `inputsFrom` every subproject shell.

`.mo` files are rendered with `subproject_name` and `subproject_version`, the rest is copied.

## Not obvious

- The hooks run inside the devshell, and evaluating the devshell evaluates `package.nix`. A lockfile that `package.nix` reads has to be shipped by the template (`Cargo.lock.mo`, `build.zig.zon.nix`, `roc.lock.json`, `bun.lock.nix`). A hook can only rewrite it.
- `inputsFrom` carries the inputs and the `shellHook`, not environment variables and not the stdenv's compiler. A `mkShellNoCC` shell that needs a linker lists `stdenv.cc` in `packages` (rust). Variables go into a `shellHook`.
- Build output goes into `.build` and is declared as a cover. Rust gets there with `target-dir` in the subproject's `.cargo/config.toml`, so plain cargo and rust-analyzer agree with `./do`. `cargoSetupHook` writes its vendoring config one directory above the source, the two merge.
- Hard links don't cross mounts, and every cover, the project and the home are separate bwrap binds even on one filesystem (`ln` gives EXDEV). A tool that hard links from a cache in the home into a covered directory silently copies instead. For bun that was every package twice, measured by content hash across the contexts. The bun and sveltekit shells set `BUN_INSTALL_CACHE_DIR=node_modules/.cache/bun`: a relative value is resolved against each project's root, so the cache is in the cover and links work. Cost: no cache shared between subprojects, and `bunx` outside a project creates `./node_modules`.
- Rejected for that: bun's global store (`BUN_INSTALL_GLOBAL_STORE`, symlinks into the home cache). It needs the isolated linker, which single-package projects don't default to, and a fresh sveltekit project still kept 51 of 56 packages project-local. Also rejected: a bun cache of symlinks into bun2nix's `bunDeps` in the store, it works but keeps two copies. `--backend=symlink` is ignored for npm packages with the isolated linker, and with the hoisted one it breaks resolution: node and vite realpath into the cache and can't find a package's dependencies from there (tested, sveltekit dev 500s). The global store kept 49 of 56 packages local even on one mount, that's bun's eligibility rules, not the sandbox. One copy per project would take a bun workspace at the ssm root, rejected because subprojects are meant to be their own units.
- The editor side is shared: `.nvim.lua.mo` enables every language server, `.ignore.mo` lists every type's generated directories. A new type adds to those if it isn't there yet, plus the grammar in its own `shell.nix.mo`.
- Rust's `[lints.rust] warnings = "deny"` is what `-Werror` is for cpp. It applies whatever the order or priority, and under `cargo clippy` it turns the clippy lints into errors too. A lint that a newer toolchain renamed or removed warns, so it fails the build: after a nixpkgs bump, render the template and run `cargo build` and `./do check` against it.

## Testing a type without the tui

`ssm add <name> <type>` ends in a `gum confirm`, it needs a tty. Rendering by hand is enough for the files: source `mo`, set `subproject_name` and `subproject_version`, render every `.mo` into a temporary directory. Then `nix develop --impure -f` an expression that wraps the rendered `shell.nix` in an outer `mkShellNoCC { inputsFrom = [ ... ]; }` like the root flake does, and `nix build --impure -f` the `package.nix`. Both take nixpkgs from `(builtins.getFlake "path:<repo>").inputs.nixpkgs`. `templates/try-ssm` is the full run, on the host.
