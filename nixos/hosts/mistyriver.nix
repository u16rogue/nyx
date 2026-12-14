{ config, ... }: {
    nyx.nixos.hosts.mistyriver = {
        platform = "x86_64-linux";

        monitors.builtin = {
            edid = { make = "Samsung Display Corp."; model = "ATNA40CU05-0"; };
            resolution = { x = 1920; y = 1200; };
            refreshrate = 60;
            scale = 1;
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
            # The panel hangs off the igpu (amdgpu_bl*). The driver's own nvidia_0 backlight controls
            # nothing and is what brightness tools may pick first. Only drop the handler while the mux
            # isn't switched to the dgpu.
            boot.extraModprobeConfig = "options nvidia NVreg_EnableS0ixPowerManagement=1 NVreg_EnableBacklightHandler=0";

            # No swap to hibernate to, an empty battery shuts down cleanly instead of losing power.
            services.upower = {
                enable = true;
                criticalPowerAction = "PowerOff";
            };
            services.fwupd.enable = true;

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
