{ inputs, pkgs, moonlight-qt, runCommand, overridesOpts ? {}, ... }: let
    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };
    jailedMoonlight = let
        jail = inputs.jail-nix.lib.init pkgs;
        moonlight-qt' = jail "moonlight-jail-nix-tmpfix" moonlight-qt (with jail.combinators; [
                network
                gui
                gpu
                (rw-bind (noescape "~/.nyx/app-fake-root/moonlight-stream/home/user") (noescape "~"))
                (add-runtime /*bash*/ ''
                    # NVIDIA requires these device nodes in addition to /dev/dri.
                    for device in /dev/nvidia*; do
                        [[ -e "$device" ]] && RUNTIME_ARGS+=(--dev-bind "$device" "$device")
                    done
                    # NixOS links this into /etc for NVIDIA. Without it NVIDIA's EGL has no wayland or gbm platform
                    egl_platforms="/run/opengl-driver/share/egl/egl_external_platform.d"
                    [[ -e "$egl_platforms" ]] && RUNTIME_ARGS+=(--ro-bind "$egl_platforms" /etc/egl/egl_external_platform.d)
                '')
            ]);
        in runCommand "moonlight-jailed" { meta.mainProgram = "moonlight-jail-nix-tmpfix"; } ''
            mkdir -p $out/share/applications
            ln -s ${moonlight-qt'}/bin $out/bin
            ln -s ${moonlight-qt}/share/icons $out/share/icons
            cp ${moonlight-qt}/share/applications/com.moonlight_stream.Moonlight.desktop \
                $out/share/applications/com.moonlight_stream.Moonlight-jail-nix-tmpfix.desktop
            substituteInPlace $out/share/applications/com.moonlight_stream.Moonlight-jail-nix-tmpfix.desktop \
                --replace-fail 'Name=Moonlight' 'Name=Moonlight (jail.nix tmpfix)' \
                --replace-fail 'Exec=moonlight' 'Exec=${moonlight-qt'}/bin/moonlight-jail-nix-tmpfix'
        ''
    ;
in if (overridesOpts.use_jail_tmpfix or false) then
    jailedMoonlight
else
    (mkNixPak {
        config = { sloth, ... }: {
            app = {
                package = moonlight-qt;
                binPath = "bin/moonlight";
            };
            flatpak.appId = "com.moonlight_stream.Moonlight";
            timeZone.enable = true;
            dbus.policies."org.freedesktop.portal.Desktop" = "talk";
            etc.sslCertificates.enable = true;
            fonts.enable = true;
            gpu.enable = true;
            bubblewrap = {
                network = true;
                # Host graphics-driver symlinks resolve into /nix/store. TODO: not do this
                bindEntireStore = true;
                clearEnv = true;
                newSession = true;
                dieWithParent = true;
                sockets = {
                    wayland = true;
                    pulse = true;
                };

                bind.ro = [
                    # NixOS links this into /etc for NVIDIA. Without it NVIDIA's EGL has no wayland or gbm platform
                    [ "/run/opengl-driver/share/egl/egl_external_platform.d" "/etc/egl/egl_external_platform.d" ]
                ];
                # NVIDIA's userspace talks to its own nodes, /dev/dri is not enough
                bind.dev = [
                    "/dev/nvidia0"
                    "/dev/nvidiactl"
                    "/dev/nvidia-modeset"
                    "/dev/nvidia-uvm"
                    "/dev/nvidia-uvm-tools"
                    "/dev/nvidia-caps"
                ];

                bind.rw = [
                    [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/moonlight-stream/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                    [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/moonlight-stream")) "/tmp" ]
                ];
                env = {
                    HOME = sloth.env "HOME";
                    XDG_RUNTIME_DIR = sloth.runtimeDir;
                    DISPLAY = sloth.env "DISPLAY";
                    XDG_CURRENT_DESKTOP = sloth.env "XDG_CURRENT_DESKTOP";
                    PIPEWIRE_REMOTE = sloth.envOr "PIPEWIRE_REMOTE" "pipewire-0";
                    PIPEWIRE_RUNTIME_DIR = sloth.envOr "PIPEWIRE_RUNTIME_DIR" sloth.runtimeDir;
                    PULSE_SERVER = sloth.envOr "PULSE_SERVER" (sloth.concat [ "unix:" sloth.runtimeDir "/pulse/native" ]);
                    PULSE_RUNTIME_PATH = sloth.envOr "PULSE_RUNTIME_PATH" sloth.runtimeDir;
                    WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
                };
            };
        };
    }).config.env
