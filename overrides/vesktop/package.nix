{ inputs, pkgs, vesktop, coreutils, dejavu_fonts, liberation_ttf, noto-fonts, noto-fonts-cjk-sans, noto-fonts-cjk-serif, noto-fonts-color-emoji, ... }: let
    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };
    config_seed = ./seed-config;
in (mkNixPak {
    config = { sloth, ... }: {
        app.package = inputs.wrappers.lib.wrapPackage {
            inherit pkgs;
            package = vesktop;
            wrapper = { exePath, ... }: /*bash*/ ''
                config_dir="$HOME/.config/vesktop"
                ${coreutils}/bin/mkdir -p "$config_dir/settings"
                ${coreutils}/bin/ln -sfnT "${config_seed}/settings.json" "$config_dir/settings.json"
                ${coreutils}/bin/ln -sfnT "${config_seed}/settings/quickCss.css" "$config_dir/settings/quickCss.css"
                if [[ ! -e "$config_dir/state.json" ]]; then
                    ${coreutils}/bin/cp "${config_seed}/state.json" "$config_dir/state.json"
                    ${coreutils}/bin/chmod u+w "$config_dir/state.json"
                fi
                if [[ ! -e "$config_dir/settings/settings.json" ]]; then
                    ${coreutils}/bin/cp "${config_seed}/settings/settings.json" "$config_dir/settings/settings.json"
                    ${coreutils}/bin/chmod u+w "$config_dir/settings/settings.json"
                fi
                exec ${exePath} --enable-features=WebRTCPipeWireCapturer --ozone-platform=wayland "$@"
            '';
        };
        app.binPath = "bin/vesktop";
        flatpak.appId = "dev.vencord.Vesktop";
        timeZone.enable = true;
        dbus.policies = {
            "org.freedesktop.Notifications" = "talk";
            "org.freedesktop.portal.Desktop" = "talk";
        };
        fonts = {
            enable = true;
            fonts = [
                dejavu_fonts
                liberation_ttf
                noto-fonts
                noto-fonts-cjk-sans
                noto-fonts-cjk-serif
                noto-fonts-color-emoji
            ];
        };
        etc.sslCertificates.enable = true;
        gpu.enable = true;
        bubblewrap = {
            network = true;
            # /run/opengl-driver is a tree of symlinks into /nix/store, only the host knows which paths
            bindEntireStore = true;
            clearEnv = true;
            newSession = true;
            dieWithParent = true;
            bind.ro = [
                [ "/etc/zoneinfo" "/usr/share/zoneinfo" ]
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
            sockets = {
                wayland = true;
                pipewire = true;
                pulse = true;
            };

            bind.rw = [
                [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/vesktop/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/vesktop")) "/tmp" ]
                [ (sloth.concat' sloth.runtimeDir "/doc/by-app/dev.vencord.Vesktop") (sloth.concat' sloth.runtimeDir "/doc") ]
            ];

            env = {
                HOME = sloth.env "HOME";
                TZDIR = "/usr/share/zoneinfo";
                XDG_RUNTIME_DIR = sloth.runtimeDir;
                XDG_CURRENT_DESKTOP = sloth.env "XDG_CURRENT_DESKTOP";
                XDG_SESSION_DESKTOP = sloth.env "XDG_SESSION_DESKTOP";
                XDG_SESSION_TYPE = sloth.envOr "XDG_SESSION_TYPE" "wayland";
                PIPEWIRE_REMOTE = sloth.envOr "PIPEWIRE_REMOTE" "pipewire-0";
                PIPEWIRE_RUNTIME_DIR = sloth.envOr "PIPEWIRE_RUNTIME_DIR" sloth.runtimeDir;
                PULSE_SERVER = sloth.envOr "PULSE_SERVER" (sloth.concat [ "unix:" sloth.runtimeDir "/pulse/native" ]);
                PULSE_RUNTIME_PATH = sloth.envOr "PULSE_RUNTIME_PATH" sloth.runtimeDir;
                WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
                NIXOS_OZONE_WL = "1";
            };
        };
    };
}).config.env
