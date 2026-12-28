{ writeShellApplication, coreutils, jq, openssh, rage, syncthing, ... }: writeShellApplication {
    name = "nyx";
    runtimeInputs = [ coreutils jq openssh rage syncthing ];
    text = builtins.readFile ./nyx;
}
