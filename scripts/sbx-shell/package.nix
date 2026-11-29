{ writeShellApplication, bubblewrap, coreutils, glibc, util-linux, nix, which, xdg-dbus-proxy, sops, yq-go, ... }: writeShellApplication {
    name = "sbx-shell";
    runtimeInputs = [ bubblewrap coreutils glibc util-linux nix which xdg-dbus-proxy sops yq-go ];
    text = builtins.readFile ./sbx-shell;
}
