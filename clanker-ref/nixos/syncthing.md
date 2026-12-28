# syncthing

Options in `nixos/default.nix` (`nyx.syncthing.devices`, `syncthing` on hosts and users), implementation in `nixos/modules/svc-syncthing.nix`, identities from `nyx host-syncthing-keygen`.

## Design

- The folder name is the channel: every host, user or outside device with the same name shares it. Peers are derived from that, a host only knows devices it shares a folder with.
- The options are at flake level because a host needs the IDs and folders of its peers. Reading them from `nixosConfigurations` would evaluate every other host.
- `keepass` is a user folder so it only reaches hosts with `user`. mistypuddle is exposed and must not get it, not even as `receiveencrypted`. There is no always-on copy by choice.
- Only `keepass` is set up, on purpose, to start small. Planned next is `music`, one way from mistypuddle (`sendonly`, a `music` directory in Transmission's downloads) to mistylake and a phone (`receiveonly`). It passed in the VM test: the directory is created in `transmission-setup`, owned by transmission with mode 770, and the `syncthing` user joins the transmission group, because Syncthing has to write its marker there.
- A host entry replaces the user's entry of the same name as a whole, `enable = false` drops it.
- One daemon per host, it runs as the user that has folders, otherwise as `syncthing`.
- LAN only: no global discovery, relays or NAT traversal, and IPv4 listeners only because hosts can have global IPv6 addresses.
- The GUI has no password, so it is a unix socket in a 0700 directory. On a tcp port any compromised local service could reconfigure the daemon.

## Gotchas

- Changing a host's `keys.pub` means a new identity from `nyx host-syncthing-keygen`, and a new ID on the phones. `_nyx/assert_hosts` (run by CI) fails until then. It checks the recipient and that the ID belongs to the certificate. It has no host key to decrypt with, so it does not prove that the private key belongs to the certificate.
- `syncthing cli` defaults to the tcp address and fails, it needs the socket.
- A new host or folder only works once every host involved is rebuilt.
- `svc-syncthing` is imported explicitly, declaring folders does not load it. The core builder asserts that a host with enabled folders runs it, otherwise the host would silently not sync while its peers wait for it.
- Folder names are asserted in the module: a folder of a host needs at least one other device with the same name, a folder of an outside device needs a host that has it. So a folder can't be added to a single host ahead of its peers.

## Testing

A three node `runNixOSTest` of the module ran in under two minutes in the sandbox. Copy the repo to a temp directory, replace the IDs, force `services.syncthing.cert`/`key` to throwaway files, set `preservation.enable = false` and blank the agenix activation scripts. Don't force `age.secrets` empty, the module reads the secret's path.
