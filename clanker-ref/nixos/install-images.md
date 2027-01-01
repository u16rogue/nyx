# Host install images (open design thread, not started)

The user wants this brought up again when a task touches installing, disko or host secrets.

## Want

- A fully custom ISO generated from a nyx host: boot it, it does everything itself and the result works.
- The same host definition also installs over ssh with nixos-anywhere.

A previous `nixos/nyxos-install` (script, manifest checks and an offline ISO) was removed on purpose: 775 lines nobody had read, and not what was wanted. Don't bring it back, `image.nix` in the history shows how the offline ISO was assembled.

## Shape proposed, not agreed on

Three steps shared by both ways in: format and mount with the host's disko script, put the host key into `/persist`, `nixos-install --system` the prebuilt closure. nixos-anywhere covers all three remotely (`--extra-files`, `--disk-encryption-keys`, `--store-paths`), the ISO runs them locally. Commands would be `nyxos install <host> <ssh target>` and `nyxos image <host>`.

The host key comes from `keys.prv.age` and its passphrase, nothing in plaintext on the ISO.

## Blockers found

- No host can be mounted on an empty disk. `/nix` is a bind of `/persist/nix` (`disko.devices.nodev` in `nixos/default.nix`) and disko doesn't create a bind's source. Fixable with a `preMountHook` on that nodev that creates it, `/persist` is already mounted at that point.
- mistypuddle depends on files that aren't declared anywhere: `/persist/etc/keys/data.key` (read by the disko script from the installer's own `/persist`, before the target's is mounted), `/persist/etc/ssh/initrd_ssh_host_ed25519_key`, the transmission credentials and the i2pd webconsole password.

## Undecided

- "Does everything" versus a confirmation before the disks are wiped.
- One ISO per host with its closure (offline, large, goes stale) or a generic one.
- Reinstalls only, or also new machines, whose keys and disk ids have to get into the repo first.

`nixos-anywhere --vm-test` tests a host's disk layout in a VM. It needs kvm, which the sandbox doesn't have.
