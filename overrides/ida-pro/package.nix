{
    inputs, pkgs, lib, stdenv, fetchurl, fetchFromGitHub, writeText, dejavu_fonts, python3,
    autoPatchelfHook, patchelf, nodejs, makeWrapper, makeDesktopItem, copyDesktopItems, symlinkJoin, writeShellScript,
    libGL, libx11, libxext, libxtst, glib, fontconfig, freetype, zlib, libxkbcommon, dbus, wayland,
    libxcb, xcb-util-cursor, libxcb-wm, libxcb-image, libxcb-keysyms, libxcb-render-util,
    overridesOpts ? {}, ...
}: let
    # absolute host directory that is bound read-write at the same path, the only way files get in and databases out
    work_dir = overridesOpts.workDir or null;

    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };

    ida-pro-unwrapped = let
        version = "9.4.260714";
        release_url = "https://vaclive.party/software/ida-pro/releases/download/${version}";
        keygen = fetchurl {
            url = "${release_url}/keygen.js";
            sha256 = "cc570f24effc008a4ebd514cc3c4fbb5db05bbdeb7f420b79fdf4ed08a4611e2";
        };
        # binary diffing to port names, types and comments to a new build. Its ML re-ranking (scikit-learn, ~650 MiB)
        # and cdifflib (not in nixpkgs) are optional and left out, it falls back to difflib and its plain heuristics
        diaphora = fetchFromGitHub {
            owner = "joxeankoret";
            repo = "diaphora";
            tag = "3.5.0";
            hash = "sha256-u+vNYztRcR4xc81iHlmoiaGtTdxInnGrP+zt0xUtA3c=";
        };
        # unique byte patterns for an address or function (Ctrl-Alt-S, or the disassembly context menu). The python
        # port, the C++ original only ships Windows DLLs. Its optional SIMD wheel is left out, it runs without it
        sigmaker = fetchurl {
            url = "https://github.com/mahmoudimus/ida-sigmaker/releases/download/v1.17.2/sigmaker.py";
            hash = "sha256-JzzE/4Cou4CPkCQCVItN6QH5lPa+IFVc2F07FJhxIt8=";
        };
        # MSVC RTTI class list, vftables, hierarchies (Alt-Shift-L). The python port of Class Informer, the C++ original
        # only ships Windows DLLs. No releases, pinned to a commit
        pyclassinformer = fetchFromGitHub {
            owner = "herosi";
            repo = "PyClassInformer";
            rev = "09b3a248ff1e67d913be6686d7e69fa1677c0442";
            hash = "sha256-+CfanjqouAYZATEkkH0k9w2sY+uqhCRDqZBmPCItU3Y=";
        };
        # the default desktop as saved by Windows/Save desktop to the registry (the $DIS$Default value of the Desktops key)
        desktop_default = writeText "ida-desktop-default.json" ''{"layout":{"main":{"type":"vsplit","children":[{"type":"hsplit","children":[{"type":"vsplit","children":["Functions","Graph overview"],"partitions":[79,21]},{"index":0,"type":"tabs","children":[{"type":"hsplit","children":["IDA View-A","Pseudocode-A"],"partitions":[50,50]},"Local Types","Imports","Exports"]}],"partitions":[12,88]},{"type":"hsplit","children":["Output","Hex View-1"],"partitions":[50,50]}],"partitions":[80,20],"area_geom":{"frame_geometry":[0,0,1058,1919],"normal_geometry":[0,0,1058,1919],"geometry":[0,0,1058,1919],"screen_number":0,"maximized":true,"fullscreen":false,"screen_width":1440}}},"widgets_config":{"Functions":{"func_sync":"off"},"IDA View-A":{"left_margin_width":75,"right_margin_width":288},"Pseudocode-A":{"ea":6443099040,"left_margin_width":100,"right_margin_width":288},"Local Types":{"partitions":[19,81],"dynamic_selection":false,"c-syntax":true},"Exports":{"tree_mode":"no_tree"},"Hex View-1":{"bytes_per_token":1,"tokens_per_line":16,"text_encoding":0,"show_text":true,"data_kind":1,"int_format":0}},"focus":"Functions","window_state":"789C9554DB4EC240103D05137DF6A169086988E1D1F809260A5EE32DA2F2E20B209446EC9A021ADEF808FD055FFC0F7F4A483D3B40355D129726D3DD66CF9C9939335B00090067AA5FB41CB03EE6BA33D15FCE375F9BB840032F0811701D4021D6679823BF9024C96C9FFFE4F7DADC36B44D7E6951A0B938244F0F6DDC904771B74FCE195F223CE9E3E214433CE1D984EE66A005D4C8C843B4D035E16F06F3319378C826812549F8D843C4C31E46E8D3A96FB03BF58C8B873B02DB78CD8297F19770C483068BECA66EFF3A793893540676116AD2B988D011E3B46D9CBC55C0DBA8F04011DAC7355D3AB49816B11B5604BEB42F60AFB59355552E0ED8C09060A31FEF1968199752899639A2D3A2320BE56EC9AFA73594D5AA9612077C28A56B17C59D85D3161BAAE8A2E76C05E17D0AAFA8DA0ABA79A812DC648A81A15CEEDE50AE4A68904699E96711A5CCA3586EE4236B511462497A8C98FFC8381651975F8CBEC656121409D18D6D498CC04680739985C066025C0A10729E3B3697E08A8DAB10D2908B70C2743AFA5729DD895382E6A2F4E95F821F92751315","closed_docks":{"[PyClassInformer]":{"options":64,"anchor":"IDA View-A"}},"synced":[["view:IDA View-A","view:Hex View-1","view:Pseudocode-A"]],"history_groups":{"Shared group 1":[".*IDA View-.*",".*Pseudocode-.*",".*Types Layout",".*Stack of.*",".*Hex View-.*"]},"inf":{"flat_dto":{"indent":16,"opcode_bytes":0,"show_line_prefix":true,"limiter":3,"xrefnum":2,"cmt_indent":40,"margin":70},"graph_dto":{"indent":0,"opcode_bytes":16,"show_line_prefix":false,"limiter":0,"xrefnum":0,"cmt_indent":24,"margin":40},"show_stack":false,"show_graph_overview":true}}'';
        # both live in the per user registry (~/.idapro/ida.reg), IDA has no cfg or env override for them
        reg_setup = writeText "ida-reg-setup.py" /*python*/ ''
            import ctypes, sys
            ida = ctypes.CDLL(sys.argv[1] + "/libida.so")
            ida.reg_exists.argtypes = [ ctypes.c_char_p, ctypes.c_char_p ]
            ida.reg_exists.restype = ctypes.c_bool
            ida.reg_str_set.argtypes = [ ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p ]
            ida.reg_int_op.argtypes = [ ctypes.c_char_p, ctypes.c_bool, ctypes.c_int, ctypes.c_char_p ]
            # the store path changes with every python bump, so it's rewritten on every start instead of once
            ida.reg_str_set(b"Python3TargetDLL", None, b"${python3}/lib/libpython${python3.pythonVersion}.so.1.0")
            # only defaults, what's picked in the GUI sticks
            if not ida.reg_exists(b"ThemeName", None):
                ida.reg_str_set(b"ThemeName", None, b"dark")
            # the quick start dialog's "Display at startup" checkbox
            if not ida.reg_exists(b"DisplayWelcome", None):
                ida.reg_int_op(b"DisplayWelcome", True, 0, None)
            # the desktop IDA applies to a new database
            if not ida.reg_exists(b"$DIS$Default", b"Desktops"):
                ida.reg_str_set(b"$DIS$Default", b"Desktops", open("${desktop_default}", "rb").read())
        '';
    in stdenv.mkDerivation {
        pname = "ida-pro-unwrapped";
        inherit version;
        src = fetchurl {
            url = "${release_url}/ida-pro_94_x64linux.run";
            sha256 = "eabb64c3c849d3858759558359e9cebcf17e2a91bcc60523533df8b84462aa54";
        };

        dontUnpack = true; # the installer is run, not unpacked
        dontStrip = true; # prebuilt, keep the binaries as shipped

        nativeBuildInputs = [ autoPatchelfHook patchelf nodejs makeWrapper copyDesktopItems ];
        # IDA bundles its own Qt 6.8 and Qt plugins (qt.conf pins them to the install dir), only the libs below it come from nixpkgs
        buildInputs = [
            stdenv.cc.cc.lib
            libGL
            libx11
            libxext
            libxtst
            glib
            fontconfig
            freetype
            zlib
            libxkbcommon
            dbus
            wayland
            libxcb
            xcb-util-cursor
            libxcb-wm
            libxcb-image
            libxcb-keysyms
            libxcb-render-util
        ];

        # wanted by bundled plugins for compositors, kiosk framebuffers and the deprecated wl-shell, IDA doesn't ship the Qt ones either
        autoPatchelfIgnoreMissingDeps = [
            "libQt6WaylandCompositor.so.6"
            "libQt6EglFSDeviceIntegration.so.6"
            "libQt6WlShellIntegration.so.6"
            "libdrm.so.2"
        ];

        installPhase = ''
            runHook preInstall
            # BitRock installer, only needs libc. Without a writable HOME it drops its .desktop file there
            cp $src installer.run
            chmod u+w,+x installer.run
            patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" installer.run
            export HOME="$(mktemp -d)"

            ida_dir="$out/opt/ida-pro"
            ./installer.run --mode unattended --unattendedmodeui none --activate_idalib 0 --prefix "$ida_dir"
            rm -rf "$ida_dir"/uninstall* "$ida_dir"/Uninstall*
            # pulls in gtk3 for nothing, the sandbox sets no platform theme
            rm "$ida_dir/plugins/platformthemes/libqgtk3.so"
            substituteInPlace "$ida_dir/cfg/idagui.cfg" --replace-fail "SHOW_BANNER = YES" "SHOW_BANNER = NO"
            # "Number of opcode bytes (graph)", only applies to databases created from now on
            substituteInPlace "$ida_dir/cfg/ida.cfg" --replace-fail "GRAPH_OPCODE_BYTES          = 0         // don't display instruction/data bytes" "GRAPH_OPCODE_BYTES          = 16"
            # IDA 9 loads a plugins/ folder carrying an ida-plugin.json. The store copy is read only, so the bytecode is
            # compiled here, hash checked because the store resets the mtimes a timestamp pyc relies on
            cp -r ${diaphora} "$ida_dir/plugins/diaphora"
            chmod -R u+w "$ida_dir/plugins/diaphora"
            # its own test suite and docs, tester/ also carries sample binaries autoPatchelf would trip on
            rm -r "$ida_dir/plugins/diaphora/tester" "$ida_dir/plugins/diaphora/doc"
            # it warns about the left out optional libraries on every start
            substituteInPlace "$ida_dir/plugins/diaphora/diaphora_config.py" --replace-fail "SHOW_IMPORT_WARNINGS = True" "SHOW_IMPORT_WARNINGS = False"
            install -Dm644 ${sigmaker} "$ida_dir/plugins/sigmaker.py"
            # its README's folder name, plugins/pyclassinformer would shadow the pyclassinformer package inside it
            install -d "$ida_dir/plugins/pci_plugin"
            cp -r ${pyclassinformer}/{ida-plugin.json,pyclassinformer_plugin.py,pyclassinformer} "$ida_dir/plugins/pci_plugin"
            chmod -R u+w "$ida_dir/plugins/pci_plugin"
            ${python3.interpreter} -m compileall -q --invalidation-mode unchecked-hash \
                "$ida_dir/plugins/diaphora" "$ida_dir/plugins/sigmaker.py" "$ida_dir/plugins/pci_plugin"

            # keygen exits 0 even when its pattern isn't found, fail loudly when a new version stops matching
            keygen_log="$(cd "$ida_dir" && node ${keygen})"
            echo "$keygen_log"
            grep -q "Patched libida.so" <<< "$keygen_log" || { echo "keygen did not patch libida.so"; exit 1; }
            [ -f "$ida_dir/idapro.hexlic" ] || { echo "keygen did not write idapro.hexlic"; exit 1; }

            mkdir -p "$out/bin"
            for prog in ida idat; do
                makeWrapper "$ida_dir/$prog" "$out/bin/$prog" --run "${python3.interpreter} -I ${reg_setup} $ida_dir"
            done
            for prog in idapyswitch hv; do
                ln -s "$ida_dir/$prog" "$out/bin/$prog"
            done
            install -Dm644 "$ida_dir/appico.png" "$out/share/icons/hicolor/128x128/apps/ida-pro.png"
            runHook postInstall
        '';

        # named after the flatpak appId so nixpak keeps it as is. No %f or MimeType, a host path isn't visible in the sandbox
        desktopItems = [ (makeDesktopItem {
            name = "com.hex_rays.ida";
            desktopName = "IDA Pro";
            comment = "The Interactive Disassembler";
            exec = "ida";
            icon = "ida-pro";
            categories = [ "Development" ];
        }) ];

        meta = {
            description = "Hex-Rays IDA Pro";
            homepage = "https://hex-rays.com/ida-pro/";
            license = lib.licenses.unfree;
            sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
            platforms = [ "x86_64-linux" ];
            mainProgram = "ida";
        };
    };

    sandboxed = (mkNixPak {
    config = { sloth, ... }: let
        # set by the entry point for --nyx-mount-cwd, /proc never has the fallback so its bind-try is skipped
        mount_cwd = sloth.envOr "NYX_IDA_MOUNT_CWD" "/proc/nyx-ida-no-cwd";
    in {
        # not through wrapPackage: its lndir output makes every file a symlink and nixpak's symlink rewrite
        # (launch.nix envOverrides) breaks on the unquoted paths of docs/gitbook/assets, which contain spaces
        app.package = ida-pro-unwrapped;

        flatpak.appId = "com.hex_rays.ida";
        timeZone.enable = true;
        # no document portal: IDA takes a flock on its input, which the portal's filesystem answers with ENOSYS
        # (xdg-desktop-portal <= 1.22.2), and it writes the database next to the input. Qt's own file dialog is used instead
        # TODO: stopgap, files outside overridesOpts.workDir can't be opened. Revisit once a portal release has the flock fix
        # (upstream commit caa5ae9), the database location still needs an answer then
        dbus.enable = false;
        fonts = {
            enable = true;
            fonts = [ dejavu_fonts ];
        };
        bubblewrap = {
            network = false;
            bindEntireStore = false;
            clearEnv = true;
            newSession = true;
            dieWithParent = true;
            sockets.wayland = true;

            bind.rw = [
                [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/ida/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/ida")) "/tmp" ]
            ] ++ lib.optional (work_dir != null) [ (sloth.mkdir work_dir) work_dir ] ++ [ [ mount_cwd mount_cwd ] ];

            env = {
                HOME = sloth.env "HOME";
                XDG_RUNTIME_DIR = sloth.runtimeDir;
                XDG_CURRENT_DESKTOP = sloth.envOr "XDG_CURRENT_DESKTOP" "";
                WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
                QT_QPA_PLATFORM = "wayland";
                TMPDIR = "/tmp";
            };
        };
    };
    }).config.env;

    entry = writeShellScript "ida" /*bash*/ ''
        printErr() {
            printf '\033[37m[\033[91merr\033[37m]\033[0m %s\n' "$1" >&2
        }

        die() {
            printErr "$1"
            exit 1
        }

        mount_cwd=0
        args=()
        for arg in "$@"; do
            if [[ "$arg" == --nyx-mount-cwd ]]; then mount_cwd=1; else args+=("$arg"); fi
        done

        unset NYX_IDA_MOUNT_CWD
        if (( mount_cwd )); then
            cwd="$(pwd -P)" || die "couldn't resolve the working directory"
            home="$(cd -- "$HOME" && pwd -P)" || die "couldn't resolve HOME"
            [[ "$cwd" =~ ^/[^/]+/[^/]+ ]] || die "refusing to mount the root or a top-level directory: $cwd"
            case "$cwd/" in
                /nix/*|/proc/*|/sys/*|/dev/*|/run/*|/tmp/*|/etc/*|/boot/*) die "refusing to mount a system directory: $cwd" ;;
            esac
            [[ "$home/" == "$cwd/"* ]] && die "refusing to mount the home directory or a parent of it: $cwd"
            [[ "$cwd" == /home/* && "$cwd" != /home/*/* ]] && die "refusing to mount a home directory: $cwd"
            [[ "$cwd/" == "$home"/.* ]] && die "refusing to mount a dot directory of the home: $cwd"
            export NYX_IDA_MOUNT_CWD="$cwd"
        fi

        exec ${sandboxed}/bin/ida "''${args[@]}"
    '';
in symlinkJoin {
    inherit (sandboxed) name;
    paths = [ sandboxed ];
    postBuild = ''
        rm "$out/bin/ida"
        ln -s ${entry} "$out/bin/ida"
    '';
    meta = ida-pro-unwrapped.meta;
}
