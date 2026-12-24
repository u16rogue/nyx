# Nixpak sandboxed overrides

Applies to the overrides that wrap a package in nixpak, the ones with `sloth` in their `package.nix` (firefox, ida-pro, keepassxc, monero-gui, moonlight-stream, obs-studio, remmina, steamguard-cli, vesktop).

## Shared conventions

- The real home is not mounted. `$HOME/.nyx/app-fake-root/<package>/$HOME` is bound to `$HOME`. The user config has to preserve that directory (`nixos/users/user.nix`).
- In obs-studio and moonlight-stream the sandbox `/tmp` is `$XDG_RUNTIME_DIR/nyx/<package>`, RAM-backed and shared between instances of the app.
- `clearEnv = true`: only the variables listed in `env` reach the app.
- `bindEntireStore` is true in every GPU app (see GPU) and false in the rest (keepassxc, steamguard-cli).
- nixpak's build rewrites every symlink of `app.package` with unquoted paths. A package whose symlinked files have spaces in their names fails the build with `find: write error`, which hits any `wrapPackage` output (all lndir symlinks). See [ida-pro.md](ida-pro.md).
- nixpak binds are all the `-try` variants. A missing device or a path that isn't mounted yet is skipped silently, the app just doesn't see it.

## GPU

nixpak's `gpu.enable` gives `/dev/dri`, two `/sys` paths and `/run/opengl-driver`. On NixOS that is not enough for three separate reasons, each GPU app's `package.nix` carries the rest itself:

- `/run/opengl-driver` is a buildEnv, a tree of symlinks into the store. With `bindEntireStore = false` every one dangles and the app silently runs without any driver (Firefox falls back to software, no WebGPU). Hence `bindEntireStore = true`.
- NVIDIA's EGL finds its wayland and gbm platforms through `/etc/egl/egl_external_platform.d`, which the NixOS nvidia module links to `/run/opengl-driver/share/egl/egl_external_platform.d`. A sandbox has no such `/etc` entry, so EGL on Wayland fails while Vulkan still works. This was the cause of the moonlight-stream EGL failure noted below. The jail.nix moonlight variant binds it by hand.
- NVIDIA's own device nodes. Only `/dev/nvidia0` is bound, a second NVIDIA GPU is not exposed.

Rejected by the user:
- A shared nixpak module imported by the packages. Each `package.nix` is a self sustained unit, the block is repeated in each.
- Passing the host's driver set (`hardware.graphics`) into the packages as `extraStorePaths` through `user.nix`. It kept the store hidden but made the packages depend on the host and put a host concern into the user config.

Resolving the driver closure at launch is not possible with nixpak, its launcher takes a static argument list. jail.nix does it with `runtime-deep-ro-bind`.

nixpak binds `/sys/devices/pci0000:00` only. A GPU under another PCI root would not be found by libdrm, not the case on the current hosts as far as the config tells.

Confirmed by the user on mistylake (Intel iGPU plus RTX 5080) for firefox, obs-studio, moonlight-stream and vesktop. monero-gui, remmina and mistyriver were not checked.

## Document portal

- A sandbox binds `$XDG_RUNTIME_DIR/doc/by-app/<appId>` to `$XDG_RUNTIME_DIR/doc`. The portal file picker (`QT_QPA_PLATFORMTHEME = "xdgdesktopportal"`) exports the chosen files there.
- Because of `-try`, a sandbox started before the document portal mounted `doc` gets no exports and no error. The Hyprland session payload calls the portal's `GetMountPoint` before starting the compositor for this reason (`overrides/hyprland/package.nix`). Other session launchers need the same.
- ida-pro does not use it, the rest of this section is why.
- The portal's filesystem answers `flock` with `ENOSYS` up to xdg-desktop-portal 1.22.2. Upstream commit `caa5ae9` forwards it to the real file, it is on main and in no release yet. An app that locks its input fails on an exported file even though it can stat, open and read it.
- A file an app creates next to an exported document is not created beside the original. The portal makes it a temp file of its own (`.xdp-<name>-XXXXXX` in the host directory). Apps that write siblings of their input (IDA's database) don't fit a single file export.
- The portal can't be told that a sandbox already sees a directory. Whether a picked file is exported or returned as its real path is decided by `flatpak info --file-access` and, without flatpak, by the `host`/`home` entries of flatpak's own metadata and override files under `~/.local/share/flatpak` (`app_has_file_access` in `document-portal/document-portal.c`). `[Context] filesystems` in the sandbox's `.flatpak-info` (nixpak's `flatpak.info`) is not read for this. So a directory bound into a sandbox still comes back as a `doc` path from the portal picker.
- Diagnosing: `busctl --user call org.freedesktop.portal.Documents /org/freedesktop/portal/documents org.freedesktop.portal.Documents List s <appId>` lists what was exported to an app, `strace -f -y` on the launcher follows through bwrap into the app.

## obs-studio

- `network = false`. Streaming and remote browser sources can't work until that changes, `etc.sslCertificates` is moot meanwhile.
- There is no recordings bind. Recordings land in the fake home on the host. An earlier README claimed `~/Videos` maps to `~/media/obs`, that was never in the code.
- Wayland only, no X11 socket. Screen capture goes through the `org.freedesktop.portal.Desktop` talk policy and the PipeWire socket.
- No webcam devices are bound.
- NVENC was missing even with working GPU access: OBS only registers its NVENC encoders when the `obs-nvenc-test` helper can dlopen NVIDIA's encoder libraries, and nixpkgs adds the driver runpath to the plugins but not to that helper unless `cudaSupport` is on. The sandbox sets `LD_LIBRARY_PATH = /run/opengl-driver/lib` instead, `cudaSupport = true` would work too but rebuilds OBS from source on every nixpkgs bump. Confirmed on mistylake: the three `obs_nvenc_*_tex` encoders register.

## moonlight-stream

- The nixpak variant used to set `LIBVA_DRIVER_NAME = "disabled"` and `QSG_RHI_BACKEND = "vulkan"` because VA-API and Qt's EGL context failed in the sandbox. Both failures came from the missing EGL platform directory (see GPU) and the variables were removed with it. The jail.nix variant never had them: there VA-API initializes (`VA-API NVDEC driver [direct backend]`), Moonlight deprioritizes it on NVIDIA by itself and picks Vulkan video decoding with the libplacebo renderer.
- The nixpak variant died silently right after the first decoder probe, before its window showed, while it still had those variables. It starts and streams since they were removed (confirmed by the user on mistylake: hardware decode 0.22 ms and render 0.47 ms, against 1 ms and 3.5 ms in software). The jail.nix variant (`use_jail_tmpfix`) was the stand-in for that crash.

## firefox

- With the GPU binds Firefox 160 runs WebRender and WebGL on the NVIDIA card (seen in `about:support` on mistylake). WebGPU still reported `navigator.gpu: null` while the `WEBGPU` feature was `available`: the API is just not exposed on Linux release builds, `dom.webgpu.enabled` in the policy `Preferences` turns it on. Confirmed on mistylake: the default adapter is the RTX 5080 through wgpu's Vulkan backend.
- Hardware video decoding is blocklisted with `FEATURE_FAILURE_VIDEO_DECODING_TEST_FAILED` (the VA-API probe fails in the sandbox). Not looked into.
