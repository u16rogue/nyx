{ writeShellApplication, bubblewrap, coreutils, glibc, util-linux, nix, which, xdg-dbus-proxy, wl-proxy, age, jq, diffutils, gnugrep, ... }: writeShellApplication {
    name = "sbx-shell";
    runtimeInputs = [ bubblewrap coreutils glibc util-linux nix which xdg-dbus-proxy wl-proxy age jq diffutils gnugrep ];
    text = builtins.readFile ./sbx-shell;
}
