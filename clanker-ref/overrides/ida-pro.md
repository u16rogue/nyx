# ida-pro

`overrides/ida-pro/package.nix` builds IDA Pro from the `.run` installer and the keygen of https://vaclive.party/software/ida-pro releases, following the Arch PKGBUILD at https://vaclive.party/arch/ida-pro-patched. A version bump means new URLs and hashes from that PKGBUILD (it lists plain sha256 hex).

## Build

- The `.run` is a BitRock InstallBuilder ELF (not Qt IFW, not makeself). It needs only libc. After `patchelf --set-interpreter` it runs fine in the nix build sandbox, so the PKGBUILD's `fakechroot` is not needed. Its only write outside `--prefix` is a `.desktop` file into `$HOME/.local/share/applications`, a temp `HOME` absorbs it. `--activate_idalib 0` keeps it from writing `~/.idapro`.
- IDA bundles Qt 6.8 with all its platform, wayland and theme plugins, and `qt.conf` (`Prefix = .`) makes it load plugins only from its own directory. Don't put nixpkgs Qt into `buildInputs` or `QT_PLUGIN_PATH`, nixpkgs' Qt is a different minor version.
- autoPatchelf misses 4 libs, all wanted by plugins a desktop session never loads (wayland compositor, eglfs, linuxfb, wl-shell). IDA doesn't ship the Qt ones either, they are in `autoPatchelfIgnoreMissingDeps`. `libqgtk3.so` is deleted so gtk3 doesn't end up in the closure.
- `keygen.js` exits 0 when its byte pattern isn't found. The build greps its output for `Patched libida.so` so a version it doesn't match fails the build instead of shipping an unlicensed IDA.
- The repo's `keygen.py` (master) is not an alternative: it targets 9.1 (modulus `EDFD425CF978`, absent from 9.4's `libida.so`) and signs with the old key. Only the release's `keygen.js` matches 9.4. nodejs is build time only, swapping it for python saves nothing in the closure.
- 9.4 ships no `hvui` or `qwingraph`, the PKGBUILD still links them. `bin/` has `ida idat idapyswitch hv`.

## nixpak

- `app.package` is the unwrapped derivation, not `inputs.wrappers.lib.wrapPackage`. That output is an lndir tree where every file is a symlink, and nixpak's symlink rewrite (`envOverrides` in nixpak `modules/launch.nix`) uses unquoted paths, so the files with spaces under `docs/gitbook/assets` fail it with `find: write error`. The same happens to any wrapped package with spaces in its file names.
- Known gaps, accepted: the portal is `talk`, which allows every portal interface (OpenURI opens URLs on the host), and the app gets the compositor's own socket. Hyprland in nyx doesn't set `ecosystem:enforce_permissions`, so that socket offers screencopy, clipboard data-control and virtual keyboard/pointer to any client.
- The desktop entry is named after `flatpak.appId` (`com.hex_rays.ida.desktop`) so nixpak doesn't rename it. Its `Exec=ida` goes through `PATH` to the nixpak launcher, nixpak only rewrites `Exec` lines holding the full `${app}/bin/ida` path. It has no `%f` and no `MimeType` on purpose: a host path passed in doesn't exist in the sandbox, only the fake home does.
- `meta.mainProgram = "ida"` is what nixpak's default `app.binPath` (`getExe`) and the final env's `mainProgram` resolve from.

## Startup defaults

- `Python3TargetDLL` (what idapyswitch sets) and `ThemeName` only exist in the per user registry `~/.idapro/ida.reg`, there is no cfg or env override. `bin/ida` and `bin/idat` are makeWrapper scripts that run `reg_setup` (ctypes on the exported `reg_str_set(name, subkey, value)` and `reg_exists(name, subkey)` of `libida.so`) before exec. The python path is rewritten on every start because the store path moves with nixpkgs, `ThemeName` and `DisplayWelcome` (the quick start dialog's "Display at startup", an int through `reg_int_op`) are only set when missing. The about banner is `SHOW_BANNER` in `cfg/idagui.cfg`, patched at build time. The python modules IDA ships are `abi3`, nixpkgs' 3.14 works (seen with 9.4.260714). The wrapper's reference to python is what puts it into the sandbox closure.

## Bundled plugins

- Diaphora and SigMaker are `PLUGIN_KEEP`, not `PLUGIN_FIX` (PyClassInformer is `PLUGIN_MULTI`). IDA only loads them once a database is open, so with no database (the startup goes straight to the empty main window) Edit/Plugins only lists IDA Feeds, which is `PLUGIN_FIX`. The user took that for the plugins missing. Neither registers its actions in batch mode.
- PyClassInformer (`herosi/PyClassInformer`, zlib, no releases so pinned to a commit) is the Class Informer for MSVC RTTI. kweatherman's C++ original is Windows only (vcxproj, DLL releases) and its 6.0.3 notes say 9.4 needed `PLUGIN_PROC` to load at all. It lives in `plugins/pci_plugin` as its README says, `plugins/pyclassinformer` would shadow the package inside. Registered as `PyClassInformer`. Author tested up to 9.3. On 9.4.260714 `pyclassinformer.msvc_rtti.rtti_parser.run()` found 93 vftables in `msvcp140.dll` (from the `msvc-runtime` wheel on PyPI, a small MSVC C++ test binary). IDA's own `rtti.so` is Borland/Delphi RTTI, MSVC RTTI naming is built into auto-analysis (`AF2_DORTTI`).
- SigMaker is the python port (`mahmoudimus/ida-sigmaker`, single `sigmaker.py` release asset, no deps, no network code), registered as `sigmaker`. The C++ original (`A200K/IDA-Pro-SigMaker`) only ships Windows DLLs. Its optional SIMD wheel (`pip install sigmaker`) isn't in nixpkgs and is left out. Ctrl-Alt-S, or the disassembly context menu. It has no hard size cap: past `max_single_signature_length` (100) or `max_xref_signature_length` (250) it asks to continue, both are set in its Options dialog.

### Diaphora

- Pinned release copied to `plugins/diaphora`. IDA 9 loads a plugin folder holding an `ida-plugin.json` (`find_plugin("diaphora")` is true in batch mode). `tester/` (sample ELFs that break autoPatchelf) and `doc/` are dropped, `others/` and `extras/` are imported and stay.
- Optional deps left out: cdifflib (not in nixpkgs, speeds up text diffing) and the ML re-ranking (scikit-learn, joblib, pandas, numpy, ~650 MiB). Its bundled model is pickled with scikit-learn 1.8.0 and loads with nixpkgs' 1.9.1 only with an `InconsistentVersionWarning`. `SHOW_IMPORT_WARNINGS` is patched off so the missing ones aren't reported on every start. Adding them means a `python3.withPackages` env on `PYTHONPATH` in the wrappers, `Python3TargetDLL` alone doesn't find an env's site-packages.
- The store copy is read only, so the bytecode is compiled at build with `--invalidation-mode unchecked-hash`, timestamp pycs would be stale after the store resets mtimes. Diaphora only writes next to the databases or to files the user picks.
- Headless export: `DIAPHORA_AUTO=1 DIAPHORA_EXPORT_FILE=<out.sqlite> [DIAPHORA_USE_DECOMPILER=1] idat -A -S<plugins/diaphora/diaphora_ida.py> <file>`. bash (1840 functions) took 71s with pseudocode. `diaphora.py a.sqlite b.sqlite -o diff.db` diffs outside IDA. It needs its own directory on `sys.path`, so not with `python -I`.

## Testing headless

- `idat -A -c -S<script> -L<log> <file>` in batch mode stops with `License not yet accepted` until the EULA is accepted once. The GUI asks on first start. Headless it can be accepted in a throwaway `HOME` by calling the exported `reg_int_op(name, save=true, 1, NULL)` from `libida.so` through ctypes for `"EULA 90"` through `"EULA 94"` (`"EULA 94"` alone is not enough). There is no `reg_write_int` export. A python script passed with `-S` runs through IDAPython in batch mode too.
- A good log shows `Hex-Rays Decompiler plugin has been loaded` with `License: 14-0000-FFFF-88`. That was seen for 9.4.260714, outside the nixpak sandbox.
