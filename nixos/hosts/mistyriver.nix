{ config, ... }: {
    nyx.nixos.hosts.mistyriver = {
        platform = "x86_64-linux";

        monitors.builtin = {
            edid = { make = "Samsung Display Corp."; model = "ATNA40CU05-0"; };
            resolution = { x = 1920; y = 1200; };
            refreshrate = 60;
            scale = 1;
            backlight = "amdgpu_bl*";
        };

        keys = {
            pub = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPYWxa99sHJ94Cb69bbD+dBknEJNcVRDerPmsgrEdwFW root@mistyriver";
            prv = {
                age = ''
                    -----BEGIN AGE ENCRYPTED FILE-----
                    YWdlLWVuY3J5cHRpb24ub3JnL3YxCi0+IHNjcnlwdCB3Zml6dTgycjArek4xU09W
                    MEpSbnFRIDE5CmJONTVrdHBRM1B5bHlocHA5VVdiQjdFTUcrcjhxZ1ovRE56OGhi
                    TVlKNzQKLS0tIEhVSlBzc2ZLQ0tEYjNGdHpXNC9jYkhwamtITnlRM0FiWXd6NlBV
                    MmI5S2sKk0LJtiova6v3buVtZ1cR/i7cGDCT8PS+hLkQF2AFLSzCfCwRWnpQq1F+
                    g1y0sAGx+m3LyX3IfHpHUI3lu0xNgvIeVe4cTtpT4WP6VAjtFIEe+nmkqsywDJQy
                    bc8xbV72ZaP1lXeQywoR9LqbcCTRJ1xmNeZ2wvN7XoIXDfmj8Alb8kmpmku7Wh3l
                    COnfO5oAbuypQ90d1e8Cfui3RB9OA6jgQinGahFYyEWz2CMOVNz3t3hojpreNRSV
                    TCW49nr96/wKz0aoMmuyZUeOC0voiFdEIs6YULpnjOeNJdO2DsPJ8PZSRps5z9Oq
                    EBkdJiUgIdzb9mhEdrIoy/TdsD5lWAn9NsMc5rPIPWOS6hvzbGPZ/z3yeI7LhcnC
                    8gvT0S3f6uDQL6pw+L2uFGE2cO9ddREHQs6SeugquFmOgqi2MrGBcjjcMcIT05oo
                    BI9R6iwZhwoNiX2LHH8RpdnOuOcUYaqdR+5kRY7XYMSdhxVLbZIu1A2NHnJqcRb5
                    oJypW3TpUp5BCU3Skri6/FEJXSyAJ61qUotfHwyuv7QCmm9y3+ze25HUEi2QMjDf
                    yXQ72l2pEoI+BIICl9VDwQw=
                    -----END AGE ENCRYPTED FILE-----
                '';
            };
        };

        syncthing = {
            id = "YVCPKBB-HD3C4XW-MNKKTZJ-SHZP7WK-AW3THZV-LU6Y7YM-EMCMZGZ-N4RLQAH";
            cert = ''
                -----BEGIN CERTIFICATE-----
                MIIBoDCCAVKgAwIBAgIJAJYMJxJ5FunUMAUGAytlcDBKMRIwEAYDVQQKEwlTeW5j
                dGhpbmcxIDAeBgNVBAsTF0F1dG9tYXRpY2FsbHkgR2VuZXJhdGVkMRIwEAYDVQQD
                EwlzeW5jdGhpbmcwHhcNMjYxMjI4MDAwMDAwWhcNNDYxMjIzMDAwMDAwWjBKMRIw
                EAYDVQQKEwlTeW5jdGhpbmcxIDAeBgNVBAsTF0F1dG9tYXRpY2FsbHkgR2VuZXJh
                dGVkMRIwEAYDVQQDEwlzeW5jdGhpbmcwKjAFBgMrZXADIQANMmZiwcRitUK6+Zeg
                eJiAZ7Xj6C+AAkzk3m1FRf8uqaNVMFMwDgYDVR0PAQH/BAQDAgWgMB0GA1UdJQQW
                MBQGCCsGAQUFBwMBBggrBgEFBQcDAjAMBgNVHRMBAf8EAjAAMBQGA1UdEQQNMAuC
                CXN5bmN0aGluZzAFBgMrZXADQQDJM2/faYLUmhicAZFWx0HQOizNVrrBqCdCAVZt
                R0yIVN3XQUwkOxDVZuv5eAq4tTAykgbSZcpWQd+rsrS3dnAM
                -----END CERTIFICATE-----
            '';
            key.age = ''
                -----BEGIN AGE ENCRYPTED FILE-----
                YWdlLWVuY3J5cHRpb24ub3JnL3YxCi0+IHNzaC1lZDI1NTE5IGh0RGtoUSBvL3Qx
                ZEorTEhSbWljUXlPN1gzdEdlYUdxMXlWSjRLWjMzSU9GQ0pZNUJNClBhRk41Qlh2
                cXRJVGkySVE1eUlHL1Z2d1MvVXFSZitBcDRxM3BwVksvS1kKLT4gPmQtZ3JlYXNl
                IFcjI1kgLgoxMnJVaEdwTHkwa0kxNkQwUjVEWkZhYjMyc0N6cHJCZ011UEJheHds
                bVlhSjEyMTRuTmZadW1BcnlKM1R3UQotLS0gRXF0OE1DdkZyc3dlNlNMazJlelN3
                YnZmSDlVbmJ5bDl3SWh6VE16ak93VQpgFt0XEN1en2idUT+lNnFBQBL+nYcYZo3u
                PnW8ZyxLnmjNUQRnplpR/yoLwRoxHMKZBHR4WU6Vv7GJkpggxuQ7+zYt2fg4bIdf
                M0Or25Wqj8VDyMGecwTzKCVOlh8CWKlPTFUG9Bo+Hel5kr2Yo2FNjV7Cf+UKGM2M
                XNhwfh8AI5RT0uB+Y9jw3emQcE2yeXU6jG9s6id8
                -----END AGE ENCRYPTED FILE-----
            '';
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
                # asusd keeps what asusctl sets (charge limit, profiles, fan curves, keyboard lighting) here
                "/etc/asusd"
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
                cpu-amd
                gpu-nvidia
                luks
                networkmanager
                mdns-query
            ];

            services.asusd.enable = true;
            services.power-profiles-daemon.enable = true;
            hardware.nvidia.powerManagement.enable = true;
            # The only sleep state is s2idle. Without S0ix the dgpu stays powered through it, the driver
            # reports support on this board but leaves it disabled.
            boot.extraModprobeConfig = "options nvidia NVreg_EnableS0ixPowerManagement=1";

            # No swap to hibernate to, an empty battery shuts down cleanly instead of losing power.
            services.upower = {
                enable = true;
                criticalPowerAction = "PowerOff";
            };
            services.fwupd.enable = true;

            services.syncthing.openDefaultPorts = true;

            system.stateVersion = "25.11";
            boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usbhid" "rtsx_pci_sdmmc" ];
            disko.devices.disk.nvme0 = let id = "/dev/disk/by-id/nvme-eui.e8238fa6bf530001001b448b4cc0a506"; in {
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
                        persist = {
                            size = "100%";
                            label = "primary";
                            device = "${id}-part2";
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
        };
    };
}
