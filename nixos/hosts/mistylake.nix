{ config, ... }: {
    nyx.nixos.hosts.mistylake = {
        platform = "x86_64-linux";

        monitors = let
            left = {
                edid = { make = "Stores Automated Systems Inc"; model = "HDMI"; serial = "V9U170100001"; };
                resolution = { x = 1440; y = 900; };
                refreshrate = 75.11;
                position = { x = 0; y = 0; };
                workspaces = {
                    "2" = {};
                    "4" = {};
                };
            };
            right = {
                edid = { make = "ASUSTek COMPUTER INC"; model = "VG249Q3A"; serial = "R7LMTF074236"; };
                resolution = { x = 1920; y = 1080; };
                refreshrate = 165;
                position = { x = left.resolution.x; y = 0; };
                workspaces = {
                    "1" = {};
                    "3" = {};
                    "5" = {};
                };
            };
        in { inherit left right; };

        keys = {
            pub = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE0ZgVVQZfW3BYIUT3fa9T1ncUnpIF+X8ZZysapPU5nQ root@mistylake";
            prv = {
                age = ''
                    -----BEGIN AGE ENCRYPTED FILE-----
                    YWdlLWVuY3J5cHRpb24ub3JnL3YxCi0+IHNjcnlwdCBzSVZNVHRzT2cxK0lMWFFi
                    UWVTU25nIDE4CitxMEttaitmWHk0MXNyNFpSY0p6TlZjY1kzR014ZS9IN0NpT2lM
                    MlVPcXMKLS0tIFVKOEhRU3dsbTk3ZitXNWJFcHhKdTAzd2c3UUdiSy94R3lNd0c0
                    Qjk3K28KMjOXqSZN+Dyrqh/eFVCLgTaPW7cXfIwCGd0yBVyLU8FW0MAn9+sA7Ezv
                    E1f3v4Ar71Zxo+2Ou/AJbx1ZGKiMWCbekM6A/+ZNkAW4et6WoBUolZy1Et09EaNe
                    52ZKmY7uHCp+cD5p5dj5fwgdmyEIuulyCgF7udSVC0ODuSojnCxiZajszbqsVNvg
                    Tg7/JxdyOCvMAiYmiq9208JIUfEdMu0WMz/jKOZENA3dvpY7B64/bFbw9MdhEfeC
                    LA4IZ8diJqx+7uqfYpBQQvLD+QCI+goSWrsAS1s/0/hTDbXRVayD+HtoxwQJPLNs
                    NRyBkxx+VzDWIkALRy19j5WigUPBmsVBkQX5psebJlJPcWUm1nSKFJI9zhq3Bkqw
                    gi+/fRD+ExTMQWEwI4B/gQCkoG2KHStRxqDAPRHfbdzdCZcq4sY7S5lSp8Dk1YQh
                    JfWiiwMmbN4HWMG4k6TR+S2OM324Q4fls6a6fCHkBXW4wDeB5jMe8RG74eQx5IuD
                    Kk4ArrQ9TaTgz8ll17LLMW9hzeiRtfPdjPcutWISVdnK/6aUScOsMLOv2uOBQH0w
                    zS59HS4IUAEmZq8nk4Fdwfg=
                    -----END AGE ENCRYPTED FILE-----
                '';
                sha256 = "6866baa25c2a18c4f739b09a122aedf7953a72ae8c9a5adb4a12b1444e575ba6";
            };
        };

        ephemeralfs.preserve = {
            directories = [
                # System state
                { directory = "/var/lib/nixos"; inInitrd = true; }
                "/var/lib/systemd/coredump"
                "/var/log"
                # Networking
                "/etc/NetworkManager/system-connections"
                { directory = "/var/lib/NetworkManager"; mode = "0700"; } # secret_key (stable addresses, dhcp identity), leases
                # Bluetooth
                "/var/lib/bluetooth"
            ];
            files = [
                { file = "/etc/machine-id"; inInitrd = true; }
                { file = "/etc/ssh/ssh_host_ed25519_key"; how = "symlink"; configureParent = true; }
                { file = "/etc/ssh/ssh_host_ed25519_key.pub"; how = "symlink"; configureParent = true; }
            ];
        };

        users = with config.nyx.nixos.users; [
            user
        ];

        configuration = { self, pkgs, ... }: {
            imports = with self.modules.nixos; [
                systemd-boot
                cpu-intel
                gpu-nvidia
                luks
                networkmanager
                mdns-query
                swraid
            ];

            environment.systemPackages = [
            ];

            system.stateVersion = "25.11";
            boot.initrd.availableKernelModules = [ "xhci_pci" "ahci" "nvme" "usbhid" "usb_storage" "sd_mod" ];
            disko.devices = {
                disk = {
                    nvme0 = let id = "/dev/disk/by-id/nvme-eui.0025384751a1d7e4"; in {
                        type = "disk";
                        device = id;
                        content = {
                            type = "gpt";
                            partitions = {
                                legacy = {
                                    size = "511M";
                                    label = "primary";
                                    device = "${id}-part1";
                                    content = {
                                        type = "filesystem";
                                        format = "ext4";
                                    };
                                };
                                raid = {
                                    size = "100%";
                                    label = "primary";
                                    device = "${id}-part2";
                                    content = {
                                        type = "mdraid";
                                        name = "nixos:persist-raid";
                                    };
                                };
                            };
                        };
                    };
                    nvme1 = let id = "/dev/disk/by-id/nvme-eui.0025384751a1db23"; in {
                        type = "disk";
                        device = id;
                        content = {
                            type = "gpt";
                            partitions = {
                                ESP = {
                                    size = "511M";
                                    type = "EF00";
                                    label = "ESP";
                                    device = "${id}-part1";
                                    content = {
                                        type = "filesystem";
                                        format = "vfat";
                                        mountpoint = "/boot";
                                        mountOptions = [ "fmask=0077" "dmask=0077" ];
                                    };
                                };
                                raid = {
                                    size = "100%";
                                    label = "primary";
                                    device = "${id}-part2";
                                    content = {
                                        type = "mdraid";
                                        name = "nixos:persist-raid";
                                    };
                                };
                            };
                        };
                    };
                };
                mdadm."nixos:persist-raid" = {
                    type = "mdadm";
                    level = 0;
                    metadata = "1.2";
                    content = {
                        type = "luks";
                        name = "persist-luks";
                        content = {
                            type = "filesystem";
                            format = "ext4";
                            extraArgs = [ "-L" "persist" ];
                            mountpoint = "/persist";
                        };
                    };
                };
            };
        };
    };
}
