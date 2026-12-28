{ writeShellApplication, coreutils, gawk, iproute2, socat, ... }: writeShellApplication {
    name = "moonlight-serve";
    # moonlight is taken from PATH on purpose, pairing has to land in the one the user streams with
    runtimeInputs = [ coreutils gawk iproute2 socat ];
    text = builtins.readFile ./moonlight-serve;
}
