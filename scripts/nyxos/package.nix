{ writeShellApplication, coreutils, deploy-rs, jq, openssh, rom, ... }: writeShellApplication {
    name = "nyxos";
    # nix, nixos-rebuild and sudo come from the host
    runtimeInputs = [ coreutils deploy-rs jq openssh rom ];
    text = builtins.readFile ./nyxos;
}
