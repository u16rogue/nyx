{
    inputs = {
        nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
        flake-parts.url = "github:hercules-ci/flake-parts";
        preservation.url = "github:nix-community/preservation";
        wrappers = {
            url = "github:lassulus/wrappers";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        nixpak = {
            url = "github:nixpak/nixpak";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        disko = {
            url = "github:nix-community/disko";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        deploy-rs = {
            url = "github:serokell/deploy-rs";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        ragenix = {
            url = "github:yaxitech/ragenix";
            inputs.nixpkgs.follows = "nixpkgs";
        };
    };

    outputs = inputs@{ self, nixpkgs, ... }: inputs.flake-parts.lib.mkFlake { inherit inputs; } ({ config, ... }: {
        flake.nyx = config.nyx; # export `nyx` options

        imports = [
            inputs.flake-parts.flakeModules.modules
            ./templates
            ./overrides
            ./scripts
            ./nixos
        ];

        systems = [ "x86_64-linux" ];
        perSystem = { self', config, pkgs, system, lib, ... }: {
            _module.args.pkgs = import nixpkgs {
                inherit system;
                config.allowUnfree = true;
                overlays = [(final: prev: let pins = lib.pipe inputs [
                    (lib.filterAttrs (n: _: lib.hasPrefix "nixpkgs-" n))
                    (lib.mapAttrs' (n: v: lib.nameValuePair (lib.removePrefix "nixpkgs-" n) v.legacyPackages.${prev.stdenv.hostPlatform.system}))
                ]; in {
                    # opencode = pins.opencode.opencode;
                })];
            };

            devShells.default = pkgs.mkShellNoCC {
                packages = with pkgs; [
                    jujutsu git # version control
                    rage        # secrets
                    gum         # used by ssm
                    nil lua-language-server bash-language-server shellcheck # editor, the servers are enabled in .nvim.lua
                    # tree-sitter grammars, <pkg>/share/nvim/site/parser reaches neovim's runtimepath through XDG_DATA_DIRS
                    (pkgs.linkFarm "nvim-grammars" (map (lang: {
                        name = "share/nvim/site/parser/${lang}.so";
                        path = "${pkgs.vimPlugins.nvim-treesitter.grammarPlugins.${lang}}/parser/${lang}.so";
                    }) [ "fish" "kdl" "nu" ]))
                ];
                shellHook = let
                    # lua-language-server definitions, one per Lua config so they're separate workspaces
                    hyprland-luarc = pkgs.writeText "hyprland-luarc.json" (builtins.toJSON {
                        runtime.version = "Lua 5.5";
                        workspace = { checkThirdParty = false; library = [ "${pkgs.hyprland}/share/hypr/stubs" ]; };
                    });
                    neovim-luarc = pkgs.writeText "neovim-luarc.json" (builtins.toJSON {
                        runtime = {
                            version = "LuaJIT";
                            path = [ "?.lua" "?/init.lua" "lua/?.lua" "lua/?/init.lua" ]; # require() also searches lua/, like neovim's runtimepath does
                        };
                        workspace = {
                            checkThirdParty = false;
                            useGitIgnore = false;
                            library = [ "${pkgs.neovim-unwrapped}/share/nvim/runtime/lua" "\${3rd}/luv/library" ] ++ map (p: "${p.plugin or p}/lua") self'.packages.neovim.plugins;
                        };
                    });
                in /*bash*/ ''
                    export NIX_FRAGMENT="default"
                    export PATH="$PATH:$PWD/_nyx:$PWD/templates"
                    if [ -d "$PWD/overrides" ]; then
                        ln -sfn ${hyprland-luarc} "$PWD/overrides/hyprland/.luarc.json"
                        ln -sfn ${neovim-luarc} "$PWD/overrides/neovim/.luarc.json"
                    fi
                    export JJ_CONFIG="''${JJ_CONFIG:-''${XDG_CONFIG_HOME:-$HOME/.config}/jj/config.toml}:$PWD/.jj.toml:$PWD/.jj/local.toml"
                '';
            };
        };

        flake.sbxShell.mounts."." = "rw";
        flake.sbxShell.covers = [ ".worktrees" ];
        flake.sbxShell.hook.initEnd = /*bash*/ ''
            if command -v nvim &> /dev/null; then
                export EDITOR=nvim
            fi

            if (( $# == 0 )) && command -v zellij &> /dev/null; then
                zellij_args=()
                if [[ -f "$PWD/.nyx-sbx/share/zellij.kdl" ]]; then
                    zellij_args+=(--layout "$PWD/.nyx-sbx/share/zellij.kdl")
                fi
                exec zellij "''${zellij_args[@]}" attach --create main
            fi
        '';
    });
}
