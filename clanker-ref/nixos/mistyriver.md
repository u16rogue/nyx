# mistyriver (ROG Zephyrus G14 GA403UV)

Hybrid laptop: Radeon 780M igpu (`1002:1900`) drives the panel (`card2-eDP-2`, `amdgpu_bl*`), RTX 4060 dgpu (`10de:28e0`) on the open driver with fine-grained runtime D3. The only sleep state is `s2idle`. No mux attribute is exposed (`/sys/class/firmware-attributes` is empty).

- asusd (asusctl 6.5) keeps every setting in `/etc/asusd/*.ron`: charge limit (`asusd.ron`), the lid's Slash led bar (`slash.ron`), keyboard lighting and its boot/sleep power states (`aura_19b6.ron`). The root is a tmpfs, so `/etc/asusd` is preserved in `nixos/hosts/mistyriver.nix`. Settings are made with `asusctl` on the machine, not declared: the nixpkgs module's `asusdConfig` options write read-only store files of the whole RON, which pins the asusctl version's format and conflicts with the preserved directory.
- User intent as of 2026-12-14: Slash bar disabled with all its show-on flags off, keyboard backlight off with every power state off, charge limit 80.
- The nvidia driver registers its own `nvidia_0` backlight that controls nothing. `NVreg_EnableBacklightHandler=0` removes it so `brightnessctl -c backlight` can only pick the igpu's. Revisit if the dgpu ever drives the panel.
- The brightness keys (Fn+F2/F3) arrive as `XF86MonBrightness*` from `Asus WMI hotkeys`, they had no Hyprland bind before. brightnessctl is built with `ENABLE_SYSTEMD`, it goes through logind and needs no udev rule or video group.
- The machine has no sshd. Temporary access was given with a foreground sshd on another port (own config, `PAMServiceName login` because root's password is locked, a temporary `sshd` privsep user, StrictModes off for a key under `/tmp`), not by enabling `ssh-server`.
