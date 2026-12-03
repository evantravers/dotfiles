# Installer ISO for the Fusion VM (machines/vm.nix). Boot media, not a
# machine: it only runs long enough for nixos-anywhere to install the VM.
#
# The stock NixOS minimal installer, plus your SSH key and the VMware guest
# tools. Boot it and run nixos-anywhere from the Mac straight away: no
# password to set first. Build it on an aarch64-linux machine (see README).
{ modulesPath, ... }: {
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
    # nixos-anywhere builds in the installer, so it needs the same caches
    # as the finished system, or it compiles llm-agents from source.
    ../modules/binary-caches.nix
    ../modules/vmware-fusion.nix
  ];

  nixpkgs.hostPlatform = "aarch64-linux";

  networking.hostName = "vm-installer";

  # The installer already runs sshd; this key lets you log in without
  # setting a root password first.
  users.users.root.openssh.authorizedKeys.keys = [ (import ../users/evantravers/ssh-key.nix) ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Shorter build: skip the slow, maximum compression.
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";
}
