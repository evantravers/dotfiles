# DigitalOcean droplet: a remote dev box reached through Rex over Tailscale.
#
# Rex runs its own Tailscale node inside the server, so the droplet needs no
# tailscaled and no open ports. Install with nixos-anywhere (see README).
{ inputs, modulesPath, ... }:
let
  sshKey = import ../users/evantravers/ssh-key.nix;
in
{
  imports = [
    inputs.disko.nixosModules.disko
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  # Disk: BIOS boot on the droplet's virtio disk. disko fills in grub.devices.
  disko.devices.disk.main = {
    device = "/dev/vda";
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        boot = {
          size = "1M";
          type = "EF02"; # BIOS boot partition for GRUB
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
  boot.loader.grub.enable = true;

  # DigitalOcean hands out the public IP through its metadata service.
  services.cloud-init = {
    enable = true;
    network.enable = true;
  };
  networking = {
    hostName = "droplet";
    # cloud-init writes networkd config; don't let dhcpcd fight it.
    useNetworkd = true;
    useDHCP = false;
  };

  # No public ports. sshd runs, but only `rex fwd` can reach it.
  networking.firewall.enable = true;
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings.PasswordAuthentication = false;
  };

  users.users.root.openssh.authorizedKeys.keys = [ sshKey ];
  users.users.evantravers = {
    # Fixed so nixos-anywhere's `--chown ... 1000:100` matches.
    uid = 1000;
    extraGroups = [ "wheel" ];
    # Keep the Rex user service, and its sessions, running while logged out.
    linger = true;
    openssh.authorizedKeys.keys = [ sshKey ];
  };
  # There is no password to type, so sudo can't ask for one.
  security.sudo.wheelNeedsPassword = false;

  home-manager.users.evantravers = {
    services.rex = {
      enable = true;
      tailscale = {
        enable = true;
        hostname = "droplet";
        # One-time key, copied in by nixos-anywhere --extra-files.
        authKeyFile = "/home/evantravers/.config/rex/tailscale-authkey";
      };
    };

    programs = {
      llama-cpp.enable = false; # too heavy for a droplet CPU
      email.enable = false; # needs `op read`; no 1Password CLI here
      tiny.enable = false; # same reason (irc.nix)
    };
  };

  system.stateVersion = "26.11";
}
