{ writeShellApplication, bubblewrap, coreutils, glibc, util-linux, nix, which, xdg-dbus-proxy, age, ... }: writeShellApplication {
    name = "sbx-shell";
    runtimeInputs = [ bubblewrap coreutils glibc util-linux nix which xdg-dbus-proxy age ];
    text = builtins.readFile ./sbx-shell;
}
