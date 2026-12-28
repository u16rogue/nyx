# nyx
my nix slop

## General

* This repo is ***explicit*** inverse ignore. Everything is ignored by default and must be explicitly included by excluding it from the glob within the `.gitignore`. Every unignore is anchored with a leading `/` (`!/flake.nix`) so it only applies to its own directory and doesn't leak into subdirectories. A utility script [mkignore](./scripts/mkignore/mkignore) is available to auto generate these ignore files.

* Any code or wall of text written by a clanker must be disclosed for sanity.

* Q: Why a separate `nyx` "namespace" ? A: To query `#nyx` for the builtin scripts, to extend `nixosSystem` way beyond (especially `users.users.*.*`), to make things easier to assert, and to minimize duplication (eg. if the `users` extended options was implemented in nixosSystem).

* Naming
    * `nyx` = flake (available in flake level `.#nyx.*`)
    * `nyxos` = nixos options/modules derived/provided by nyx (available in nixos level `.#nixosConfigurations.host.config.nyxos.*`)

* Separation of concern. Things should go where they belong.
    * The desktop is a user preference. It goes to the [user](./nixos/users/)
    * Hardware is a host concern, therefore it goes to the hosts' configuration (hosts importing cpu-* and gpu-* modules) while audio (pipewire module) is a user concern and therefore it goes to the user who wants audio's `host-configuration`. (i think this is grammatically incorrect and im not delegating that judgement to a clanker)
        * The thought process is as follows: if no user wants pipewire/audio there will be no host with pipewire/audio.
    * Its okay to define these modules multiple times (per user and per host) as long as its clear. eg. gpg-agent module defined for a user because they use it for git and for a host because they use it to sign backups therefore the host and user will both import the `flake.modules.nixos.gpg-agent` module.

## Contents

* [scripts](./scripts) - A set of custom scripts
    * Each entry is treated as a package with its own dependencies and contains its own `package.nix` and the actual script itself as a plain file.
    * Script entries are aggregated by [scripts/default.nix](./scripts/default.nix) filtering for entries that have `package.nix` on them and added as a `packages` entry via flake-parts.
    * Entries are **not** flake-part modules and should be treated as their own standalone unit.
    * A custom `writeNuShellApplication` that mirrors nix `writeShellApplication` is made available which creates the executable package and also installs it as a nushell module that becomes available to nushell. This is useful to preserve nushell data allowing nushell scripts that just runs while also having them as proper modules that can be used in a nu shell operation.

* [overrides](./overrides) - A set of customized packages
    * Each entry is an override of an existing package exported via its own `package.nix`.
    * Each package should be self contained (eg. homeless) and be treated as a standalone.
    * Packages are aggregated by [overrides/default.nix](./overrides/default.nix) filtering for entries that have `package.nix` on them and added as a `packages` entry via flake-parts.
    * Entries are **not** flake-part modules and should be treated as their own standalone unit.
    * Package entries uses [wrappers](https://github.com/lassulus/wrappers).
    * Packages that expose `overridesOpts` can be further customized, for example `package.override { overridesOpts = { color = "#fff"; }; }`.
    * Sandboxed overrides uses `$HOME/.nyx/app-fake-root/<package>` as its bind point

* [templates](./templates) - A set of templates with flakes. Mostly for development.

* [nixos](./nixos) - NixOS configurations.
    * [nyxos-install](./nixos/nyxos-install) - Clanker-written, directly runnable installation script with automatic `nix shell` dependencies; bootstraps host identity and persistence, and can build a host-specific offline installer ISO.
    * `nyx` related options are defined in [nixos/default.nix](./nixos/default.nix)
    * Host configurations must provide the disks for the paths `/boot` and `/persist`. Hosts should follow the common `fileSystems` provided by `nyx`.
    * Systems/NixOS/Hosts are expected to use an ephemeral filesystem where each host and user are required to explicitly state which files and directories are to be preserved.
        * `ephemeralfs.preserve.partial.directories` (hosts and users) are for state that doesn't need saving but shouldn't sit on the tmpfs root, like caches. They are kept in a generation at `/persist/.partial/generation/<timestamp>` that survives reboots until `sudo nyx-efsp new` asks for an empty one for the next boot. `nyx-efsp gc` (also run by `nyx-gc`) removes the generations no longer in use. Part of the preservation builder in [nixos/default.nix](./nixos/default.nix), with [nyx-efsp](./scripts/nyx-efsp/nyx-efsp) managing the generations.
    * `syncthing.folders.<name>` (hosts and users) syncs a directory with every device that has a folder of the same name. User paths are relative to the home, host paths are absolute and replace the user entry of the same name. Hosts need an identity from `nyx host-syncthing-keygen <host>`, devices outside of nyx go to `nyx.syncthing.devices`. Implemented by [svc-syncthing](./nixos/modules/svc-syncthing.nix).
    * [modules](./nixos/modules) - Set of flake-parts `nixos` modules. All `*.nix` are aggregated and imported to be available.
        * service modules...
            * `svc-*` should be in its base preconfigured state and should not modify anything external such as opening ports. that should be something the host should decide.
                * the only exception are for "meta" services. services for the host and other services (idk whats a good term for this) such as reverse proxies, mdns, vpn, etc...
            * should provide configuration necessary to its host via `nyxos.<exact module name>` and defaults should not assume the shape (eg. ports are expected but setting a subpath by default is not)
    * [hosts](./nixos/hosts) - Set of flake-parts+nyx modules specifically defining host machines.
        * All `*.nix` are aggregated and imported to be evaluated.
        * Hosts must derive its users from `nyx.nixos.users`.
        * `nixosSystem` are managed by `nyx` and the entries must ***not*** provide its own `flake.nixosConfigurations` attr.
        * All host must provide its own ed25519 keys. The `nyx` script provides multiple utilities for managing this.
    * [users](./nixos/users) - Set of flake-parts+nyx modules.

* [legacy](https://github.com/u16rogue/dotfiles/tree/nix/self) - My old nixos config (dropped from this repo)

* [_nyx](./_nyx) + [workflows](./.github/workflows) - Meta folder(s). Contains scripts that are meant for automation. ~~Mostly~~ 99% written by clankers.
    * Flake check
    * [assert_hosts](./_nyx/assert_hosts) - Checks host registration against `nixosConfigurations`, requires at least one uniquely named registered user object, verifies `networking.hostName`, ensures `/boot` and `/persist` are wired correctly, validates `keys.pub` and `keys.prv`, verifies password recipients, and verifies syncthing identities (the id belongs to the certificate, the key is encrypted for its host).
    * [assert_templates](./_nyx/assert_templates) - Ensure the `dev` template's `.nyx-sbx` files and lock inputs are in sync with the root.
    * [overrides/firefox/addons-assert.sh](./overrides/firefox/addons-assert.sh) - Ensure addon configuration entries are valid addons.
    * [scan_hosts](./_nyx/scan_hosts) - Scans every host's runtime closure for CVEs (NVD via vulnix) without building it and reports the nixpkgs pin age. Runs daily via [security-scan](./.github/workflows/security-scan.yml), which keeps a `nyx-security` issue updated, comments only on new findings and requests a lock bump when something critical/high appears or the pin is older than 14 days. False positives go to [scan_whitelist.toml](./_nyx/scan_whitelist.toml); every entry needs a `comment` and an `until` date ([assert_scan_whitelist](./_nyx/assert_scan_whitelist)).
    * [update_lock](./_nyx/update_lock) + [scan_diff](./_nyx/scan_diff) - [update-lock](./.github/workflows/update-lock.yml) bumps every input weekly (templates synced), proposes it as a single `bot/flake-lock` PR with the per-host CVE delta and dispatches `Asserts` and [lock-gate](./.github/workflows/lock-gate.yml) on it, which builds every host and fails if the bump introduces open critical/high findings.
    * [adopt_lock](./_nyx/adopt_lock) - The bot PR is never merged. Once its checks pass, this re-commits its lock files as your own signed commit on `main` (refusing if the bot branch is stale, touches anything else, or the commit isn't signed), so `main` only contains your signed commits.
    * [release_hosts](./_nyx/release_hosts) - After the asserts pass on `main`, evaluates every host's system and, only when one changed, commits a new `hosts.json` to the separate `<repo>-release` repository (pushed with the `NYX_RELEASE_DEPLOY_KEY` deploy key secret). Hosts importing the [auto-upgrade](./nixos/modules/auto-upgrade.nix) module poll it hourly by default (from the sources the host must set in `nyxos.auto-upgrade.sources`) and rebuild from that exact commit only when their entry differs from the running system.
