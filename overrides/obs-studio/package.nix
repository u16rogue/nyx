{ inputs, pkgs, obs-studio, ... }: let
    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };
in (mkNixPak {
    config = { sloth, ... }: {
        app = {
            package = obs-studio;
            binPath = "bin/obs";
        };
        flatpak.appId = "com.obsproject.Studio";
        timeZone.enable = true;
        dbus.policies = {
            "org.freedesktop.portal.Desktop" = "talk";
            "org.freedesktop.Notifications" = "talk";
        };
        etc.sslCertificates.enable = true;
        fonts.enable = true;
        gpu.enable = true;
        bubblewrap = {
            network = false; # dont think i need it
            # /run/opengl-driver is a tree of symlinks into /nix/store, only the host knows which paths
            bindEntireStore = true;
            clearEnv = true;
            newSession = true;
            dieWithParent = true;
            sockets = {
                wayland = true;
                pipewire = true;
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
                [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/obs-studio/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/obs-studio")) "/tmp" ]
                [ (sloth.concat' sloth.runtimeDir "/doc/by-app/com.obsproject.Studio") (sloth.concat' sloth.runtimeDir "/doc") ]
            ];
            env = {
                HOME = sloth.env "HOME";
                XDG_RUNTIME_DIR = sloth.runtimeDir;
                XDG_CURRENT_DESKTOP = sloth.env "XDG_CURRENT_DESKTOP";
                XDG_SESSION_DESKTOP = sloth.env "XDG_SESSION_DESKTOP";
                XDG_SESSION_TYPE = sloth.envOr "XDG_SESSION_TYPE" "wayland";
                PIPEWIRE_REMOTE = sloth.envOr "PIPEWIRE_REMOTE" "pipewire-0";
                PIPEWIRE_RUNTIME_DIR = sloth.envOr "PIPEWIRE_RUNTIME_DIR" sloth.runtimeDir;
                PULSE_SERVER = sloth.envOr "PULSE_SERVER" (sloth.concat [ "unix:" sloth.runtimeDir "/pulse/native" ]);
                PULSE_RUNTIME_PATH = sloth.envOr "PULSE_RUNTIME_PATH" sloth.runtimeDir;
                WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
                # NVENC is only offered when the `obs-nvenc-test` helper can load NVIDIA's encoder libraries,
                # nixpkgs gives the plugins the driver runpath but not that helper (unless built with cudaSupport)
                LD_LIBRARY_PATH = "/run/opengl-driver/lib";
                QT_QPA_PLATFORM = "wayland";
                QT_QPA_PLATFORMTHEME = "xdgdesktopportal"; # Host file picker with document exports.
            };
        };
    };
}).config.env
