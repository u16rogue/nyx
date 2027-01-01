{ ... }: {
    nyx.nixos.users.user = { name, ... }: {
        password = ''
            -----BEGIN AGE ENCRYPTED FILE-----
            YWdlLWVuY3J5cHRpb24ub3JnL3YxCi0+IHNzaC1lZDI1NTE5IGwxamN3ZyBhL2Qz
            aCtaMzFjNXQzUWZkUTZ6dC85WWJNMDhjMjE1YkdqbFpsb2RHWnlrClQxVjRFOWxG
            eHYrR2c3K3QyYmJIcjk1aUFRdGg2aHVnUHFlaUZhSHlzeG8KLT4gc3NoLWVkMjU1
            MTkgaHREa2hRIGdIUDV2OHRsWm10ZEU0b1ZvT0dNTktGdHlSY1JMSW1kRmRQb3Nv
            U1ZESDgKeTMwQndGSml0aEdib1VyTXBWUmNQN2xiayt6RnJPYk9QMERlaGlkVWJV
            dwotPiBpO3AiVi1ncmVhc2UgUD8gVydqI0Y4YWsKdG8yQkVMemZmOWF3emRzU040
            TjRFM3htRmpvSEhkaFJ6UTQKLS0tIDFQa1VSQlJhZ09rZHcrK3VZQ0llUTFIZlYv
            eXIyekQ3dU9WMWFoQ0d0ZGMKToQvGiLgiA6rR6pCcs3HQkVPjNWGICkihsP+ZFW/
            NqGeg3hqgEelofLUpTxDUtdR8jrf5SyMY/arfjX27rJC5OKdOhPa8fyzZV0U5Pye
            Yi2SNvX5PfLle6uZzbPie5q0PiRY2klYOL9q
            -----END AGE ENCRYPTED FILE-----
        '';

        ephemeralfs.preserve = {
            files = [];
            directories = [
                ".ssh"
                ".gnupg"
                "downloads"
                "media"
                "documents"
                "projects"

                ".local/state/wireplumber" # volumes and default devices
                ".nyx/sbx-shell" # @scripts/sbx-shell default context store
                ".local/state/moonlight-serve" # sunshine web ui password

                ".nyx/app-fake-root/firefox"
                ".nyx/app-fake-root/monero-gui"
                ".nyx/app-fake-root/moonlight-stream"
                ".nyx/app-fake-root/obs-studio"
                ".nyx/app-fake-root/steamguard-cli"
                ".nyx/app-fake-root/vesktop"
            ];
            partial.directories = [
                ".cache"
                ".config/nushell"
                ".local/share/flatpak/db"
                ".local/state/yazi"
                ".nyx/app-fake-root/keepassxc" # keepass has nothing important to save
                ".config/dconf" # gtk settings

                # sandboxed app temp data
                ".nyx/app-fake-root/firefox/home/${name}/.cache"
                ".nyx/app-fake-root/monero-gui/home/${name}/.cache"
                ".nyx/app-fake-root/moonlight-stream/home/${name}/.cache"
                ".nyx/app-fake-root/obs-studio/home/${name}/.cache"
                ".nyx/app-fake-root/obs-studio/home/${name}/.config/obs-studio/logs"
                ".nyx/app-fake-root/obs-studio/home/${name}/.config/obs-studio/profiler_data"
                ".nyx/app-fake-root/steamguard-cli/home/${name}/.cache"
                ".nyx/app-fake-root/vesktop/home/${name}/.cache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/Cache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/Code Cache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/DawnGraphiteCache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/DawnWebGPUCache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/GPUCache"
                ".nyx/app-fake-root/vesktop/home/${name}/.config/vesktop/sessionData/GPUPersistentCache"
            ];
        };

        syncthing.folders.keepass = {
            path = "documents/keepass";
            versioning = { type = "staggered"; params.maxAge = "31536000"; };
        };

        host-configuration = { self, ... }: {
            imports = with self.modules.nixos; [
                pipewire
                gpg-agent
                hyprland-prerequisites
                svc-syncthing
            ];
        };

        configuration = { pkgs, nyx, ... }: {
            isNormalUser = true;
            extraGroups = [ "wheel" ];
            shell = nyx.pkgs.nushell;
            packages = [
                # Shell
                nyx.pkgs.fish
                nyx.pkgs.nushell
                # Desktop
                (nyx.pkgs.hyprland.override {
                    overridesOpts.monitors = nyx.host.monitors;
                    hyprpaper = nyx.pkgs.hyprpaper.override { overridesOpts.wallpaper = "/home/${name}/media/wallpaper"; };
                    mako = nyx.pkgs.mako.override { overridesOpts.monitor = if nyx.host.name == "mistylake" then nyx.host.monitors.left else null; };
                    inherit (nyx.pkgs) waybar fuzzel ghostty;
                })
                # Scripts
                nyx.pkgs.tmuxss
                nyx.pkgs.sbx-shell
                nyx.pkgs.git-log
                nyx.pkgs.jj-push
                nyx.pkgs.mkignore
                nyx.pkgs.moonlight-serve
                nyx.pkgs.nix-develop
                nyx.pkgs.nix-pkgvercmp
                nyx.pkgs.nix-sync-lock-from-nixos
                nyx.pkgs.nyx-gc
                nyx.pkgs.nyxos
                nyx.pkgs.repo-init
                # Nyx packages
                nyx.pkgs.firefox
                nyx.pkgs.keepassxc
                nyx.pkgs.monero-gui
                (nyx.pkgs.ida-pro.override { overridesOpts.workDir = "/home/${name}/projects/@re"; })
                nyx.pkgs.moonlight-stream
                nyx.pkgs.neovim
                nyx.pkgs.obs-studio
                nyx.pkgs.opencode
                nyx.pkgs.steamguard-cli
                nyx.pkgs.tmux
                nyx.pkgs.vesktop
                nyx.pkgs.yazi
                nyx.pkgs.zellij
                # direct nixpkgs
                pkgs.git
                pkgs.jujutsu
                pkgs.jq
                pkgs.bubblewrap
                pkgs.btop
                pkgs.wiremix
                pkgs.mpv
            ];
        };
    };
}
