{ inputs, pkgs, qt5, dejavu_fonts, writeText, fetchurl, ... }: let
    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };
    ida-pro-installer = fetchurl {
        url = "https://vaclive.party/software/ida-pro/releases/download/9.4.260714/ida-pro_94_x64linux.run";
        hash = "eabb64c3c849d3858759558359e9cebcf17e2a91bcc60523533df8b84462aa54";
    };
in (mkNixPak {
    config = { sloth, ... }: {
        app = {
            package = inputs.wrappers.lib.wrapPackage {
                inherit pkgs;
                package = null;
            };
            binPath = "";
        };

        flatpak.appId = "com.hex_rays.ida";
        timeZone.enable = true;
        dbus.policies."org.freedesktop.portal.Desktop" = "talk";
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
            extraStorePaths = [ qt5.qtwayland.bin ];
            sockets.wayland = true;

            bind.rw = [
                [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/ida/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/ida")) "/tmp" ]
                [ (sloth.concat' sloth.runtimeDir "/doc/by-app/com.hex_rays.ida") (sloth.concat' sloth.runtimeDir "/doc") ]
            ];

            env = {
                HOME = sloth.env "HOME";
                XDG_RUNTIME_DIR = sloth.runtimeDir;
                XDG_CURRENT_DESKTOP = sloth.env "XDG_CURRENT_DESKTOP";
                WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
                QT_QPA_PLATFORM = "wayland";
                QT_QPA_PLATFORMTHEME = "xdgdesktopportal";
                QT_PLUGIN_PATH  = "${qt5.qtwayland.bin}/lib/qt-${qt5.qtbase.version}/plugins:${qt5.qtbase.bin}/lib/qt-${qt5.qtbase.version}/plugins";
                TMPDIR = "/tmp";
            };
        };
    };
}).config.env
