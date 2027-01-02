{ config, inputs, lib, self, ... }: {
    imports = lib.pipe [ ./hosts ./users ./modules ] [
        (builtins.map (subdir: lib.pipe (builtins.readDir subdir) [
            (lib.filterAttrs (filename: filetype: filetype == "regular" && builtins.match ".*\\.nix" filename != null))
            builtins.attrNames
            (builtins.map (filename: subdir + "/${filename}"))
        ]))
        lib.flatten
    ];

    config.flake.nixosConfigurations = lib.flip lib.mapAttrs config.nyx.nixos.hosts (hostname: nyxhost: inputs.nixpkgs.lib.nixosSystem {
        specialArgs = {
            inherit inputs self;
            nyx = {
                pkgs = self.packages.${nyxhost.platform};
                host = nyxhost;
            };
        };
        modules = let
            nyxhost_users = lib.pipe nyxhost.users [
                (builtins.map (nyxuser: lib.nameValuePair nyxuser.name nyxuser))
                lib.listToAttrs
            ];
        in [
            inputs.disko.nixosModules.disko
            inputs.preservation.nixosModules.default
            inputs.ragenix.nixosModules.default
            # Host defined config
            nyxhost.configuration
            # Core builder
            ({ config, modulesPath, pkgs, nyx, ... }: {
                imports = [(modulesPath + "/installer/scan/not-detected.nix")];
                # Defaults
                time.timeZone = lib.mkDefault "Asia/Taipei";
                documentation.nixos.enable = lib.mkDefault false;
                documentation.doc.enable = lib.mkDefault false;
                documentation.info.enable = lib.mkDefault false;
                # Enforced
                nix.settings.experimental-features = [ "nix-command" "flakes" "pipe-operators" ];
                networking.hostName = hostname;
                users.mutableUsers = false;
                networking.firewall.enable = true;
                nixpkgs.config.allowUnfree = true;
                # `nix run nixpkgs#<unfree>`, the command line doesn't see the config above
                nix.registry.nixpkgs.to = {
                    type = "path";
                    path = pkgs.writeTextDir "flake.nix" ''
                        {
                            outputs = _: let nixpkgs = builtins.getFlake "path:${inputs.nixpkgs}?narHash=${inputs.nixpkgs.narHash}"; in nixpkgs // {
                                legacyPackages = builtins.mapAttrs (system: _: import nixpkgs { inherit system; config.allowUnfree = true; }) nixpkgs.legacyPackages;
                            };
                        }
                    '';
                };
                nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ]; # would follow the registry to a flake without the package set
                nixpkgs.hostPlatform = nyxhost.platform;
                age.identityPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
                security.sudo.wheelNeedsPassword = true;
                systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];
                # User Builder
                users.users = (lib.flip lib.mapAttrs nyxhost_users (_: nyxhost_user: nyxhost_user.configuration { inherit nyx pkgs config; })) // {
                    root.hashedPassword = "!"; # disable root user authentication
                };
                # Enforced fs structure
                disko.enableConfig = true;
                disko.devices.nodev = {
                    "/" = {
                        fsType = "tmpfs";
                        mountOptions = [ "defaults" "size=1G" "mode=755" ];
                    };
                    "/nix" = {
                        device = "/persist/nix";
                        fsType = "none";
                        mountOptions = [ "bind" ];
                    };
                };
                fileSystems = {
                    "/".neededForBoot = true;
                    "/nix" = {
                        depends = [ "/persist" ];
                        neededForBoot = true;
                    };
                    "/persist" = {
                        depends = [ "/" ];
                        neededForBoot = true;
                    };
                };

                assertions = let
                    assertFileSystemMountPoint = mount_point: let fs = config.fileSystems.${mount_point} or {}; in {
                        assertion = (fs.device or "") != "" && (fs.fsType or "") != "";
                        message = "nyx host '${hostname}' must provide a ${mount_point} filesystem device and type.";
                    };
                in [
                    (assertFileSystemMountPoint "/boot")
                    (assertFileSystemMountPoint "/persist")
                    {
                        assertion = let nyxhost_user_names = builtins.map (nyxhost_user: nyxhost_user.name) nyxhost.users; in builtins.length nyxhost_user_names == builtins.length (lib.unique nyxhost_user_names);
                        message = "nyx host '${hostname}' must not assign a user more than once.";
                    }
                    {
                        assertion = let nyxhost_workspaces = lib.concatMap (monitor: builtins.attrNames monitor.workspaces) (builtins.attrValues nyxhost.monitors); in builtins.length nyxhost_workspaces == builtins.length (lib.unique nyxhost_workspaces);
                        message = "nyx host '${hostname}' must not pin a workspace to more than one monitor.";
                    }
                    {
                        assertion = builtins.all (monitor: (monitor.id == null) != (monitor.edid == null)) (builtins.attrValues nyxhost.monitors);
                        message = "nyx host '${hostname}' monitors must set exactly one of `id` or `edid`.";
                    }
                    {
                        assertion = let
                            folders = lib.foldl' (folders: nyxhost_user: folders // nyxhost_user.syncthing.folders) {} nyxhost.users // nyxhost.syncthing.folders;
                        in builtins.any (folder: folder.enable) (builtins.attrValues folders) -> config.services.syncthing.enable;
                        message = "nyx host '${hostname}' has syncthing folders but does not import the `svc-syncthing` module.";
                    }
                ];
            })
            # Host users host configuration
            { imports = lib.flip lib.mapAttrsToList nyxhost_users (_: nyxhost_user: nyxhost_user.host-configuration); }
            # User password builder
            ({ config, pkgs, ... }: let deriveAgeAttr = username: "nyx.secrets.user.${username}.password"; in {
                age.secrets = lib.flip lib.mapAttrs' nyxhost_users (username: nyxhost_user: lib.nameValuePair (deriveAgeAttr username) {
                    file = pkgs.writeText (deriveAgeAttr username) nyxhost_user.password;
                    mode = "0400";
                });
                users.users = lib.flip lib.mapAttrs nyxhost_users (username: _: { hashedPasswordFile = config.age.secrets."${deriveAgeAttr username}".path; });
            })
            # Ephemeral file system preservation builder
            ({ config, utils, nyx, ... }: let
                # Partial preservation (efsp): directories kept off the tmpfs root in a generation on disk, which
                # survives reboots until `nyx-efsp new` asks for an empty one. The mounts are plain preservation
                # ones backed by `<partial>/current`, a symlink `nyx-efsp boot` points to this boot's generation.
                partial_dir = "/persist/.partial"; # also the default of the `nyx-efsp` script
                partial_current = "${partial_dir}/current";
                partial_users = lib.flip lib.mapAttrs nyxhost_users (_: nyxuser: nyxuser.ephemeralfs.preserve.partial.directories);
                has_partial = nyxhost.ephemeralfs.preserve.partial.directories != [] || builtins.any (directories: directories != []) (builtins.attrValues partial_users);
            in {
                preservation = {
                    enable = true;
                    preserveAt."/persist" = {
                        inherit (nyxhost.ephemeralfs.preserve) files directories;
                        users = lib.flip lib.mapAttrs nyxhost_users (_: nyxuser: {
                            inherit (nyxuser.ephemeralfs.preserve) files directories;
                        });
                    };
                    preserveAt.${partial_current} = lib.mkIf has_partial {
                        directories = nyxhost.ephemeralfs.preserve.partial.directories;
                        users = lib.mapAttrs (_: directories: { inherit directories; }) partial_users;
                    };
                };

                environment.systemPackages = lib.mkIf has_partial [ nyx.pkgs.nyx-efsp ];

                systemd.services.nyx-efsp = lib.mkIf has_partial (let
                    state = config.preservation.preserveAt.${partial_current};
                    mount_units = lib.pipe (state.directories ++ lib.concatMap (user: user.directories) (builtins.attrValues state.users)) [
                        (builtins.filter (directory: directory.how == "bindmount"))
                        (map (directory: "${utils.escapeSystemdPath directory.directory}.mount"))
                    ];
                in {
                    description = "Select the partial preservation generation";
                    unitConfig = {
                        DefaultDependencies = false;
                        RequiresMountsFor = [ partial_dir ];
                    };
                    requiredBy = mount_units;
                    after = [ "systemd-remount-fs.service" ];
                    # tmpfiles would otherwise create `current` as a real directory through its rules for the paths below it
                    before = mount_units ++ [ "preservation.target" "systemd-tmpfiles-setup.service" "systemd-tmpfiles-resetup.service" ];
                    # A restart must not move `current` under the live mounts; the script also guards this by boot id
                    restartIfChanged = false;
                    serviceConfig = {
                        Type = "oneshot";
                        RemainAfterExit = true;
                        Environment = "NYX_EFSP_DIR=${partial_dir}";
                        ExecStart = "${lib.getExe nyx.pkgs.nyx-efsp} boot";
                    };
                });
            })
        ];
    });

    config.flake.deploy.nodes = lib.pipe config.nyx.nixos.hosts [
        (lib.filterAttrs (_: nyxhost: nyxhost.deploy != null))
        (lib.mapAttrs (hostname: nyxhost: let
            # The flake only provides the activation, both ends have to run the same (cached) nixpkgs deploy-rs
            pkgs = inputs.nixpkgs.legacyPackages.${nyxhost.platform}.appendOverlays [
                inputs.deploy-rs.overlays.default
                (_: prev: { deploy-rs = { inherit (inputs.nixpkgs.legacyPackages.${nyxhost.platform}) deploy-rs; inherit (prev.deploy-rs) lib; }; })
            ];
        in {
            hostname = nyxhost.deploy.address;
            profiles.system = {
                sshUser = nyxhost.deploy.user;
                user = "root";
                interactiveSudo = true;
                remoteBuild = true; # the host only takes unsigned builds from a trusted user, which is root without a password
                path = pkgs.deploy-rs.lib.activate.nixos self.nixosConfigurations.${hostname};
            };
        }))
    ];

    options.nyx.syncthing.devices = lib.mkOption {
        description = "Syncthing devices that are not nyx hosts, such as phones.";
        type = lib.types.attrsOf (lib.types.submodule {
            options.id = lib.mkOption {
                description = "Syncthing device ID.";
                type = lib.types.strMatching "^([A-Z2-7]{7}-){7}[A-Z2-7]{7}$";
            };
            options.folders = lib.mkOption {
                description = "Names of the folders shared with this device.";
                type = lib.types.listOf lib.types.str;
                default = [];
            };
        });
        default = {};
    };

    options.nyx.nixos = let
        age_armor_type = lib.types.strMatching "^-----BEGIN AGE ENCRYPTED FILE-----\n([A-Za-z0-9+/=]+\n)+-----END AGE ENCRYPTED FILE-----\n?$";
        # Keyed by folder name, every device with the same name shares that folder
        syncthing_folders_type = lib.types.attrsOf (lib.types.submodule {
            options.enable = lib.mkOption {
                description = "Whether to sync this folder.";
                type = lib.types.bool;
                default = true;
            };
            options.path = lib.mkOption {
                description = "Directory to sync.";
                type = lib.types.str;
            };
            options.type = lib.mkOption {
                description = "Direction of the sync.";
                type = lib.types.enum [ "sendreceive" "sendonly" "receiveonly" ];
                default = "sendreceive";
            };
            options.versioning = lib.mkOption {
                description = "How files replaced or deleted by other devices are kept, as in `services.syncthing.settings.folders.<name>.versioning`.";
                type = lib.types.nullOr lib.types.attrs;
                default = null;
            };
        });
    in {
        hosts = lib.mkOption {
            description = "Nyx nixos hosts";

            type = lib.types.attrsOf (lib.types.submodule ({ name, ... }: {
                options.name = lib.mkOption {
                    description = "Name derived from the enclosing `nyx.nixos.hosts` attribute.";
                    type = lib.types.str;
                    default = name;
                    readOnly = true;
                };
                options.platform = lib.mkOption { type = lib.types.str; };
                options.monitors = lib.mkOption {
                    description = "Physical monitor layout for this host, keyed by a name of your choosing (e.g. `left`).";
                    type = lib.types.attrsOf (lib.types.submodule {
                        options = {
                            id = lib.mkOption {
                                description = "Connector name (e.g. `eDP-1`).";
                                type = lib.types.nullOr lib.types.str;
                                default = null;
                            };
                            edid = lib.mkOption {
                                description = "Monitor identity as reported by its EDID. Stable across connectors and GPUs.";
                                type = lib.types.nullOr (lib.types.submodule {
                                    options = {
                                        make = lib.mkOption {
                                            description = "Manufacturer name (PNP name, e.g. `BOE`).";
                                            type = lib.types.str;
                                        };
                                        model = lib.mkOption {
                                            description = "Product name, or the hex product code (e.g. `0x06A9`) if the EDID has none.";
                                            type = lib.types.str;
                                        };
                                        serial = lib.mkOption {
                                            description = "Serial string, or null if the EDID has none.";
                                            type = lib.types.nullOr lib.types.str;
                                            default = null;
                                        };
                                    };
                                });
                                default = null;
                            };
                            resolution = lib.mkOption {
                                description = "Preferred display resolution in pixels.";
                                type = lib.types.nullOr (lib.types.submodule {
                                    options = {
                                        x = lib.mkOption { type = lib.types.int; };
                                        y = lib.mkOption { type = lib.types.int; };
                                    };
                                });
                                default = null;
                            };
                            refreshrate = lib.mkOption {
                                description = "Preferred refresh rate in hertz.";
                                type = lib.types.nullOr lib.types.number;
                                default = null;
                            };
                            position = lib.mkOption {
                                description = "Display position in the virtual layout.";
                                type = lib.types.nullOr (lib.types.submodule {
                                    options = {
                                        x = lib.mkOption { type = lib.types.int; };
                                        y = lib.mkOption { type = lib.types.int; };
                                    };
                                });
                                default = null;
                            };
                            scale = lib.mkOption {
                                description = "Display scale factor.";
                                type = lib.types.number;
                                default = 1;
                            };
                            backlight = lib.mkOption {
                                description = "Backlight device of a built-in panel, as brightnessctl names it (`/sys/class/backlight/<name>`, wildcards allowed, e.g. `amdgpu_bl*`). The brightness keys control it.";
                                type = lib.types.nullOr lib.types.str;
                                default = null;
                            };
                            enabled = lib.mkOption {
                                description = "Whether the display is enabled.";
                                type = lib.types.bool;
                                default = true;
                            };
                            workspaces = lib.mkOption {
                                description = "Workspaces pinned to this monitor, keyed by workspace name or id.";
                                type = lib.types.attrsOf (lib.types.submodule {});
                                default = {};
                                example = { "1" = {}; "3" = {}; };
                            };
                        };
                    });
                    default = {};
                };
                options.configuration = lib.mkOption {
                    description = "NixOs system for this host";
                    type = lib.types.deferredModule;
                };
                options.deploy = lib.mkOption {
                    description = "Makes this host deployable with `nyxos deploy`.";
                    type = lib.types.nullOr (lib.types.submodule {
                        options.address = lib.mkOption {
                            description = "Address ssh reaches the host at.";
                            type = lib.types.str;
                            example = "host.local";
                        };
                        options.user = lib.mkOption {
                            description = "User to ssh in as, it has to be able to sudo with a password.";
                            type = lib.types.str;
                        };
                    });
                    default = null;
                };
                options.keys = lib.mkOption {
                    description = "SSH host keys used for ssh and secrets management.";
                    type = lib.types.submodule {
                        options.pub = lib.mkOption {
                            type = lib.types.strMatching "^ssh-ed25519 [A-Za-z0-9+/]+={0,3}( .*)?$";
                            description = "Required SSH ED25519 public host key.";
                            example = "ssh-ed25519 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA+bbbbbbbbbbbbb root@host";
                        };
                        options.prv = lib.mkOption {
                            description = "Encrypted backup of the host private key. It is verified by deriving its public key and comparing it with `pub`.";
                            type = lib.types.submodule {
                                options.age = lib.mkOption {
                                    type = age_armor_type;
                                    description = "Symmetric armored encrypted backup of the host private key.";
                                    example = ''
                                        -----BEGIN AGE ENCRYPTED FILE-----
                                        ...
                                        -----END AGE ENCRYPTED FILE-----
                                    '';
                                };
                            };
                        };
                    };
                };
                options.ephemeralfs.preserve = lib.mkOption {
                    description = "Host preservation configuration.";
                    type = lib.types.submodule {
                        options.files = lib.mkOption {
                            description = "Absolute path to files for preservation.";
                            type = lib.types.listOf lib.types.raw;
                        };

                        options.directories = lib.mkOption {
                            description = "Absolute path to directories for preservation.";
                            type = lib.types.listOf lib.types.raw;
                        };

                        options.partial.directories = lib.mkOption {
                            description = "Absolute path to directories kept in a generation on disk instead of the tmpfs root, until `nyx-efsp new` resets them.";
                            type = lib.types.listOf lib.types.str;
                            default = [];
                        };
                    };
                };
                options.syncthing = lib.mkOption {
                    description = "Syncthing identity and folders of this host, used by the `svc-syncthing` module. `nyx host-syncthing-keygen` generates the identity.";
                    default = {};
                    type = lib.types.submodule {
                        options.id = lib.mkOption {
                            description = "Syncthing device ID, derived from `cert`.";
                            type = lib.types.nullOr (lib.types.strMatching "^([A-Z2-7]{7}-){7}[A-Z2-7]{7}$");
                            default = null;
                        };
                        options.cert = lib.mkOption {
                            description = "Public certificate of the device.";
                            type = lib.types.str;
                        };
                        options.key.age = lib.mkOption {
                            description = "Private key of the device, encrypted for `keys.pub`.";
                            type = age_armor_type;
                        };
                        options.folders = lib.mkOption {
                            description = "Folders synced by this host, with absolute paths. An entry replaces the one of the same name from the host's users.";
                            type = syncthing_folders_type;
                            default = {};
                        };
                    };
                };
                options.users = lib.mkOption {
                    description = "User objects assigned to this host.";
                    type = lib.types.listOf lib.types.raw;
                };
            }));
        };

        users = lib.mkOption {
            description = "Nyx nixos users";
            type = lib.types.attrsOf (lib.types.submodule ({ name, ... }: {
                options.name = lib.mkOption {
                    description = "Name derived from the enclosing `nyx.nixos.users` attribute and used for the NixOS user account and password secret.";
                    type = lib.types.str;
                    default = name;
                    readOnly = true;
                };
                options.host-configuration = lib.mkOption {
                    description = "Shared NixOS integration required by this user's environment; settings apply to the host, not exclusively to this account.";
                    type = lib.types.deferredModule;
                    default = {};
                };
                options.configuration = lib.mkOption {
                    description = "NixOS user configuration for this user.";
                    type = lib.types.raw;
                };
                options.syncthing.folders = lib.mkOption {
                    description = "Folders synced on every host this user is on, with paths relative to the home.";
                    type = syncthing_folders_type;
                    default = {};
                };
                options.password = lib.mkOption {
                    type = age_armor_type;
                    description = "Host recipient encrypted of the user's password hash.";
                    example = ''
                        -----BEGIN AGE ENCRYPTED FILE-----
                        ...
                        -----END AGE ENCRYPTED FILE-----
                    '';
                };
                options.ephemeralfs.preserve = lib.mkOption {
                    description = "User preservation configuration.";
                    type = lib.types.submodule {
                        options.files = lib.mkOption {
                            description = "Absolute path to files for preservation.";
                            type = lib.types.listOf lib.types.raw;
                        };

                        options.directories = lib.mkOption {
                            description = "Absolute path to directories for preservation.";
                            type = lib.types.listOf lib.types.raw;
                        };

                        options.partial.directories = lib.mkOption {
                            description = "Directories relative to the home kept in a generation on disk instead of the tmpfs root, until `nyx-efsp new` resets them.";
                            type = lib.types.listOf lib.types.str;
                            default = [];
                        };
                    };
                };
            }));
        };
    };
}
