# VMware Fusion virtual machine on the Mac (Apple Silicon): a place to
# build up the NixOS desktop (niri + quickshell) before it has real hardware.
#
# Install with nixos-anywhere from the NixOS installer ISO (see README).
{ inputs, ... }:
let
  sshKey = import ../users/evantravers/ssh-key.nix;
in
{
  imports = [
    inputs.disko.nixosModules.disko
    ../modules/desktop-nixos.nix
    ../modules/vmware-fusion.nix
  ];

  # Disk: Fusion boots aarch64 guests with UEFI and attaches the disk as
  # NVMe. Check with `lsblk` in the installer; older VMs may use /dev/sda.
  disko.devices.disk.main = {
    device = "/dev/nvme0n1";
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "512M";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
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
  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  networking.hostName = "vm";

  # sshd so nixos-anywhere, and you, can reach the VM from the Mac.
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
  };

  users.users.root.openssh.authorizedKeys.keys = [ sshKey ];
  users.users.evantravers = {
    extraGroups = [
      "wheel"
      "video"
    ];
    # The login screen needs a password. Change it with `passwd` after the
    # first login; NixOS only sets this when it creates the user.
    initialPassword = "nixos";
    openssh.authorizedKeys.keys = [ sshKey ];
  };
  security.sudo.wheelNeedsPassword = false;

  home-manager.users.evantravers.programs = {
    llama-cpp.enable = false; # no GPU worth using in a VM
    email.enable = false; # needs `op read`; no 1Password CLI here
    tiny.enable = false; # same reason (irc.nix)
  };

  system.stateVersion = "26.11";
}
