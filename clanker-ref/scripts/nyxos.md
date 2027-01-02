# nyxos

Rebuilds (`switch`, `boot`, `test`, `build`) and `deploy` in `scripts/nyxos/nyxos`. Separate from `nyx`, which is the flake side helper (keys, secrets), following the `nyx`/`nyxos` naming of the root README.

- Build and activation are separate steps. Piping `nixos-rebuild` into `rom` puts sudo's prompt behind the pipe. The build runs unprivileged in `rom build`.
- sudo is asked for before the build so it can run unattended. A root shell waits on a fifo for the store path and execs `nixos-rebuild --store-path` with it, EOF (failed build, ctrl-c) ends it. `sudo -v` with a keepalive was rejected: cached credentials are usable by everything else on that terminal during the build.
- `rom build` takes nix flags only after `--` and keeps the exit code of a failed build or evaluation. In a pipe, `rom --json` is for records without the `@nix ` prefix, `nix --log-format internal-json` needs plain `rom`.
- `deploy` builds the profile on the host with `rom` first (`--store ssh-ng://`), deploy-rs (`remoteBuild`) then finds it built. The flake is locked to one rev before both.
- `deploy` asks for the remote sudo password before the build and checks it over ssh. deploy-rs would only ask after it and reads from the terminal only, so `script` hands it over on a pty. No ssh `ControlMaster`: magic rollback's confirmation has to be a new connection.
- `-i` loads the key into an ssh-agent that only lives for the run, so a passphrase is asked for once and up front. Nix and deploy-rs open several connections.
- It logs in as the host's `deploy.user`. Building here and copying is refused for that user: unsigned paths need a `trusted-users` entry, which is passwordless root. Derivations and sources are content addressed, so an untrusted user can copy those.
- `deploy` defaults to the pushed flake because the working directory is writable by the sandbox and deploying is root on the target.
- deploy-rs doesn't parse a quoted node name (`flake#"host"`), only a bare identifier.
- `flake.deploy.nodes` is derived in `nixos/default.nix` from the hosts with a `deploy` entry. The deploy-rs input only provides the activation lib, the binary is nixpkgs' on both ends and their versions have to match.
- `--skip-checks`: deploy-rs otherwise runs `nix flake check` over every host.
- Magic rollback covers a switch that breaks ssh, not a configuration that only fails at boot (initrd ssh, luks).
- The sandbox has no mdns, a deploy tested in it stops at resolving the `.local` address.
