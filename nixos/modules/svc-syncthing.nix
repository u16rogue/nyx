{ config, ... }: let
    nyx_config = config.nyx;
in {
    flake.modules.nixos.svc-syncthing = { config, lib, pkgs, nyx, ... }: let
        inherit (nyx) host;
        secret_name = "nyx.secrets.host.${host.name}.syncthing";
        state_dir = "/var/lib/syncthing";

        folder_users = builtins.filter (user: user.syncthing.folders != {}) host.users;
        run_user = if folder_users == [] then null else (builtins.head folder_users).name;

        hostFolders = host: lib.filterAttrs (_: folder: folder.enable)
            ((lib.foldl' (folders: user: folders // user.syncthing.folders) {} host.users) // host.syncthing.folders);
        folders = lib.mapAttrs (_: folder: folder // {
            path = if lib.hasPrefix "/" folder.path then folder.path else "${config.users.users.${run_user}.home}/${folder.path}";
        }) (hostFolders host);
        # Every device, with the names of the folders it takes part in
        peers = lib.mapAttrs (_: peer_host: {
            inherit (peer_host.syncthing) id;
            folders = builtins.attrNames (hostFolders peer_host);
        }) (lib.filterAttrs (_: peer_host: peer_host.syncthing.id != null) nyx_config.nixos.hosts) // nyx_config.syncthing.devices;
        folderPeers = name: builtins.attrNames (lib.filterAttrs (peer_name: peer: peer_name != host.name && builtins.elem name peer.folders) peers);
    in {
        assertions = [
            {
                assertion = host.syncthing.id != null;
                message = "nyx host '${host.name}' uses syncthing without an identity, generate one with `nyx host-syncthing-keygen ${host.name}`.";
            }
            {
                assertion = builtins.length folder_users <= 1;
                message = "nyx host '${host.name}' has more than one user with syncthing folders, a single daemon can't own the files of both.";
            }
        ] ++ (let
            durable_dirs = let
                states = builtins.attrValues (lib.filterAttrs (at: _: !lib.hasPrefix "/persist/.partial" at) config.preservation.preserveAt);
                preserved = lib.concatMap (state: state.directories ++ lib.concatMap (user: user.directories) (builtins.attrValues state.users)) states;
            in map (entry: entry.directory) preserved
                ++ builtins.attrNames (lib.filterAttrs (_: fs: fs.fsType != "tmpfs") config.fileSystems);
        in lib.mapAttrsToList (name: folder: {
            assertion = builtins.any (dir: folder.path == dir || lib.hasPrefix "${lib.removeSuffix "/" dir}/" folder.path) durable_dirs;
            message = "syncthing folder '${name}' of nyx host '${host.name}' is at ${folder.path}, which is not preserved.";
        }) folders)
        ++ lib.mapAttrsToList (name: _: {
            assertion = folderPeers name != [];
            message = "syncthing folder '${name}' of nyx host '${host.name}' is shared with no other device, the name has to be the same on every device.";
        }) folders
        ++ lib.mapAttrsToList (name: device: let
            unknown_folders = lib.subtractLists (lib.concatMap (peer_host: builtins.attrNames (hostFolders peer_host)) (builtins.attrValues nyx_config.nixos.hosts)) device.folders;
        in {
            assertion = unknown_folders == [];
            message = "syncthing device '${name}' lists folders that no nyx host has: ${lib.concatStringsSep ", " unknown_folders}.";
        }) nyx_config.syncthing.devices;

        age.secrets = lib.mkIf (host.syncthing.id != null) {
            ${secret_name}.file = pkgs.writeText secret_name host.syncthing.key.age;
        };

        preservation.preserveAt."/persist".directories = [
            { directory = state_dir; inherit (config.services.syncthing) user group; mode = "0700"; }
        ];

        services.syncthing = {
            enable = true;
            user = lib.mkIf (run_user != null) run_user;
            group = lib.mkIf (run_user != null) config.users.users.${run_user}.group;
            dataDir = state_dir;
            configDir = state_dir;
            cert = lib.mkIf (host.syncthing.id != null) "${pkgs.writeText "syncthing-cert.pem" host.syncthing.cert}";
            key = lib.mkIf (host.syncthing.id != null) config.age.secrets.${secret_name}.path;
            # Has no password. On a tcp port any local process could reconfigure the daemon through it.
            guiAddress = "/run/syncthing/gui.sock";
            overrideDevices = true;
            overrideFolders = true;
            settings = {
                options = {
                    # IPv4 only, the hosts have global IPv6 addresses and this is meant to stay on the LAN
                    listenAddresses = [ "tcp4://0.0.0.0:22000" "quic4://0.0.0.0:22000" ];
                    localAnnounceEnabled = true;
                    globalAnnounceEnabled = false;
                    relaysEnabled = false;
                    natEnabled = false;
                    urAccepted = -1;
                    crashReportingEnabled = false;
                };
                devices = lib.genAttrs (lib.unique (lib.concatMap folderPeers (builtins.attrNames folders))) (name: { inherit (peers.${name}) id; });
                folders = lib.mapAttrs (name: folder: {
                    inherit (folder) path type versioning;
                    devices = folderPeers name;
                }) folders;
            };
        };

        systemd.services.syncthing = {
            unitConfig.RequiresMountsFor = [ state_dir ] ++ lib.mapAttrsToList (_: folder: folder.path) folders;
            serviceConfig.RuntimeDirectoryMode = "0700";
        };
    };
}
