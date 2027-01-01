{
    inputs = {
        nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
        flake-parts.url = "github:hercules-ci/flake-parts";
    };

    outputs = inputs@{ flake-parts, ... }: flake-parts.lib.mkFlake { inherit inputs; } {
        flake.description = "Template Description";
        imports = [];
        systems = [ "x86_64-linux" ];
        perSystem = { pkgs, ... }: {
            devShells.default = pkgs.mkShellNoCC {
                packages = [];
                shellHook = /*bash*/ ''
                    export NIX_FRAGMENT="default"
                '';
            };
        };

        flake.sbxShell = {
            mounts."." = "rw";
            hook.initEnd = /*bash*/ ''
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
        };
    };
}
