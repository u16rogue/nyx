# ssm secrets

Project secrets for ssm projects, with SecretSpec. Code is the `secrets (secretspec)` block at the end of `templates/ssm/.ssm/ssm`. The sandbox side (unwrapping the key, trust, the replay guard) is in [scripts/sbx-shell.md](../scripts/sbx-shell.md).

## Layout

- `secretspec.toml`: the declarations, `require_reason = false` (agents in the sandbox would have to give a reason on every access), one `[providers]` alias per store, `[profiles.default.defaults]` using `dev`.
- `secrets/<store>.age`: a store, one age file holding every secret of it (SecretSpec's age provider, armored dotenv inside). `secrets/<store>.recipients`: its roster, age public keys with a `# name` line above each. Anyone in a roster reads all of that store, separate audiences need separate stores (`ssm secrets store prod`) and profiles.
- `secrets/keys/gpg_<fingerprint>` / `pass_<name>`: everyone's age private key, wrapped by its owner. The filename is the whole convention, it tells sbx-shell and ssm which one is yours without any metadata.
- Inverse ignores: `secrets/.gitignore` and `secrets/keys/.gitignore` list every file, the modes keep them in step.

## How it got here

Decided over several iterations with the user, each step rejected for a reason that still applies:

- sops with gpg recipients: a gpg fingerprint only names a key, every collaborator has to import every other gpg public key to rekey. Rejected for that friction.
- sops with one shared project key wrapped per person (`_key` in `.sops.yaml`): rotating it brings the key exchange back. Rejected.
- sops with per person keys and our own `_keys`/`_entries` in `.sops.yaml`: worked, but our own bookkeeping on top of sops, and `ssm` had to generate the rules.
- SecretSpec: its age provider is that model already, a roster of self contained public keys, and every write re-encrypts to the whole roster. It was first rejected because sbx-shell would run it on the host against a `secretspec.toml` the sandbox can edit (it can run commands: `type = "command"`, `*_cmd` provider options). That went away once the user accepted the key inside the sandbox: secretspec runs only inside, sbx-shell never executes it.
- Lost with sops: placing a file at a fixed path (`at`), folder secrets, whole `.env` files (each variable is declared on its own). `as_path` gives a temp path in a variable instead.

## Not obvious

- Joining doesn't re-encrypt: a new roster entry opens the store only after someone who can read it writes (`secretspec set`) or runs `ssm secrets refresh`, which pipes `age -d` into `age -a -R <roster>`. SecretSpec has no command for it (as of 0.21.1).
- `ssm secrets with <cmd>` runs secretspec on the host with your key in `AGE_IDENTITY`. As a child, not `exec`, so the EXIT trap removes the unwrapped key from the tmpfs.
- Inside the sandbox `keyUnlock` takes `AGE_IDENTITY` and runs no gpg.
- `key rotate` swaps your public key in the rosters, re-encrypts with the old key (it still opens the stores), then rewraps for every gpg key in this keyring and your `pass_`. Wrapped copies for gpg keys that aren't in this keyring keep the old key, the mode says so.
- `key rm` can't tell which `gpg_` files belong to the name (filenames carry fingerprints, rosters carry names), it removes `pass_<name>` and asks to delete the rest by hand.
- nixpkgs' plain `bash` has no `compgen` (no programmable completion), the run script's bash is that one.
- `ssm init` sets the secrets up after `commitStage`, straight in the project, in a subshell so a failing `die` doesn't abort the init. The files are added by a `git-add-secrets` step.
- Existing projects: `.nyx-sbx/share/secrets-migrate.sh` (untracked, a one off like the other migration scripts there) adds `secretspec age` to the devshell lines of flake.nix (sbx-shell runs `secretspec export` from the devshell) and runs the repo's `ssm secrets init --gpg <fpr>` in each template project without a `secretspec.toml` whose signing key is a gpg key in the keyring. A template project is one with the template's one line devshell package list, which also keeps the nyx repo itself out. `ssm secrets init` brings the ignores, the dev-hook has nothing to do with the secrets.

## Testing without the tui

Run `templates/ssm/.ssm/ssm` from a temp git repo with a `.gitignore`. Stub `gum` first in `PATH` (`confirm` exits a variable, `choose` and `input` print one), use a throwaway `GNUPGHOME` with a passphraseless key and `git config user.signingKey <fpr>`, and drive passphrase prompts through `script -qec`. Run in `nix shell` with `age secretspec mo jq gawk git gum util-linux` so `ssm` doesn't re-exec. A second `GNUPGHOME` without the key plus `NYX_SECRETS_KEY` plays the collaborator. The `init` tui path was not run, only its functions.
