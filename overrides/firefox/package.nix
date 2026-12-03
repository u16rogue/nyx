{ inputs, pkgs, lib, fetchurl, wrapFirefox, firefox-unwrapped, coreutils, dejavu_fonts, liberation_ttf, noto-fonts, noto-fonts-cjk-sans, noto-fonts-cjk-serif, noto-fonts-color-emoji, ... }: let
    addons = import ./addons/addons.nix;
    addon_xpis = lib.flip lib.mapAttrs addons (name: addon: fetchurl {
        name = "${name}-${addon.version}.xpi";
        inherit (addon) url sha256;
    });
    profile_seed = ./seed-profile;
    mkNixPak = inputs.nixpak.lib.nixpak {
        inherit (pkgs) lib;
        inherit pkgs;
    };
in (mkNixPak {
    config = { sloth, ... }: {
        app.package = inputs.wrappers.lib.wrapPackage {
            inherit pkgs;
            package = wrapFirefox firefox-unwrapped {
                extraPolicies = {
                    DisableTelemetry = true;
                    DisableFirefoxStudies = true;
                    DisablePocket = true;
                    OfferToSaveLogins = false;
                    DisableFormHistory = true;
                    ExtensionSettings = lib.flip lib.mapAttrs' addons (name: addon: lib.nameValuePair addon.extid {
                        installation_mode = "force_installed";
                        install_url = "file://${addon_xpis.${name}}";
                    });
                    "3rdparty".Extensions = lib.pipe addons [
                        (lib.filterAttrs (name: _: builtins.pathExists (./addons + "/${name}/settings.nix")))
                        (lib.mapAttrs' (name: addon: lib.nameValuePair addon.extid (import (./addons + "/${name}/settings.nix"))))
                    ];
                    EnableTrackingProtection = {
                        Value = true;
                        Category = "strict";
                        BaselineExceptions = true;
                        ConvenienceExceptions = false;
                    };
                    Homepage = {
                        URL = "about:blank";
                        StartPage = "none";
                        NewTabOnRestore = false;
                    };
                    NewTabPage = false;
                    HttpsOnlyMode = "enabled";
                    Certificates.ImportEnterpriseRoots = true;
                    DNSOverHTTPS = {
                        Enabled = true;
                        ProviderURL = "https://mozilla.cloudflare-dns.com/dns-query";
                        Fallback = false;
                    };
                    NetworkPrediction = false;
                    PromptForDownloadLocation = true;
                    SearchEngines = {
                        Default = "DuckDuckGo";
                        DefaultPrivate = "DuckDuckGo";
                        Add = [
                            {
                                Name = "Nixpkgs";
                                Alias = "@nixpkgs";
                                URLTemplate = "https://search.nixos.org/packages?channel=unstable&query={searchTerms}";
                            }
                            {
                                Name = "NixOs Options";
                                Alias = "@nixos";
                                URLTemplate = "https://search.nixos.org/options?channel=unstable&query={searchTerms}";
                            }
                        ];
                    };
                    SearchSuggestEnabled = false;
                    Preferences = lib.mapAttrs (_: value: value // { Status = value.Status or "user"; }) {
                        "toolkit.legacyUserProfileCustomizations.stylesheets".Value = true;
                        "browser.link.open_newwindow.restriction".Value = 0;
                        "privacy.userContext.enabled".Value = true;
                        "extensions.autoDisableScopes".Value = 0;
                        "extensions.activeThemeID".Value = addons.catppuccin.extid;
                        "browser.ctrlTab.sortByRecentlyUsed".Value = true;
                        "browser.discovery.enable".Value = false;
                        "browser.ml.chat.enabled".Value = false;
                        "browser.ml.enable".Value = false;
                        "browser.places.speculativeConnect.enabled".Value = false;
                        "browser.search.separatePrivateDefault".Value = true;
                        "browser.search.separatePrivateDefault.ui.enabled".Value = true;
                        "browser.send_pings".Value = false;
                        "browser.shopping.experience2023.enabled".Value = false;
                        "browser.tabs.hoverPreview.showThumbnails".Value = false;
                        "browser.toolbars.bookmarks.visibility".Value = "never";
                        "browser.startup.page".Value = 3;
                        "browser.urlbar.showSearchTerms.enabled".Value = false;
                        "browser.urlbar.clipboard.featureGate".Value = false;
                        "browser.urlbar.quicksuggest.enabled".Value = false;
                        "browser.urlbar.speculativeConnect.enabled".Value = false;
                        "browser.urlbar.suggest.bookmark".Value = false;
                        "browser.urlbar.suggest.engines".Value = false;
                        "browser.urlbar.suggest.history".Value = false;
                        "browser.urlbar.suggest.openpage".Value = false;
                        "browser.urlbar.suggest.quickactions".Value = false;
                        "browser.urlbar.suggest.quicksuggest.nonsponsored".Value = false;
                        "browser.urlbar.suggest.quicksuggest.sponsored".Value = false;
                        "browser.urlbar.suggest.recentsearches".Value = false;
                        "browser.urlbar.suggest.topsites".Value = false;
                        "browser.urlbar.trending.featureGate".Value = false;
                        "dom.push.enabled".Value = false;
                        "dom.webnotifications.enabled".Value = true;
                        "extensions.htmlaboutaddons.recommendations.enabled".Value = false;
                        "general.smoothScroll".Value = false;
                        "network.http.speculative-parallel-limit".Value = 0;
                        "network.predictor.enable-prefetch".Value = false;
                        "network.predictor.enabled".Value = false;
                        "network.prefetch-next".Value = false;
                        "pdfjs.enableScripting".Value = false;
                        "privacy.globalprivacycontrol.enabled".Value = true;
                        "signon.autofillForms".Value = false;
                        "signon.formlessCapture.enabled".Value = false;
                        "browser.nova.enabled".Value = false;
                        "dom.webgpu.enabled".Value = true; # off by default on Linux release builds
                    };
                };
            };
            wrapper = { exePath, ... }: /*bash*/ ''
                profile="$HOME/.mozilla/firefox/default"
                ${coreutils}/bin/mkdir -p "$profile/chrome"
                ${coreutils}/bin/ln -sfnT "${profile_seed}/profiles.ini" "$HOME/.mozilla/firefox/profiles.ini"
                ${coreutils}/bin/ln -sfnT "${profile_seed}/default/user.js" "$profile/user.js"
                ${coreutils}/bin/ln -sfnT "${profile_seed}/default/chrome/userChrome.css" "$profile/chrome/userChrome.css"
                [[ ! -e "$profile/containers.json" ]] && ${coreutils}/bin/ln -sfnT "${profile_seed}/default/containers.json" "$profile/containers.json";

                extension_dir="$profile/extensions"
                ${coreutils}/bin/mkdir -p "$extension_dir"
                ${lib.concatStringsSep "\n" (lib.flip lib.mapAttrsToList addons (name: addon: /*bash*/ ''
                    extension_path="$extension_dir/${addon.extid}.xpi"
                    if [[ -L "$extension_path" ]]; then
                        ${coreutils}/bin/ln -sfnT "${addon_xpis.${name}}" "$extension_path"
                    elif [[ ! -e "$extension_path" ]]; then
                        ${coreutils}/bin/ln -s "${addon_xpis.${name}}" "$extension_path"
                    fi
                ''))}

                exec ${exePath} -P default "$@"
            '';
        };
        app.binPath = "bin/firefox";
        flatpak.appId = "org.mozilla.firefox";
        timeZone.enable = true;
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
        dbus.policies = {
            "org.freedesktop.Notifications" = "talk";
            "org.freedesktop.portal.Desktop" = "talk";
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
                # `.local` lookups in-process: host nsswitch -> nss-mdns (from the `mdns-query` module) -> avahi.
                # Binds are skipped when missing, so hosts without the module just fall back to plain DNS
                "/etc/nsswitch.conf"
                [ "/etc/nss-mdns/lib" "/run/host-nss" ]
                [ "/run/avahi-daemon" "/var/run/avahi-daemon" ] # nss-mdns talks to avahi at /var/run/avahi-daemon/socket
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
                [ (sloth.mkdir (sloth.concat [ (sloth.env "HOME") "/.nyx/app-fake-root/firefox/" (sloth.env "HOME") ])) (sloth.env "HOME") ]
                [ (sloth.mkdir (sloth.concat' sloth.runtimeDir "/nyx/firefox")) "/tmp" ]
                [ (sloth.concat' sloth.runtimeDir "/doc/by-app/org.mozilla.firefox") (sloth.concat' sloth.runtimeDir "/doc") ]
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
                MOZ_ENABLE_WAYLAND = "1";
                NOTIFY_IGNORE_PORTAL = "1";
                LD_LIBRARY_PATH = "/run/host-nss"; # where glibc finds libnss_mdns4_minimal
            };
        };
    };
}).config.env
