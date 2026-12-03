# Dotfiles

An opinionated setup about how I want my *nix development environment and host machines configured. Presently managed through nix.

## Development Environment

![](.github/images/terminal.png)

- Neovim, BTW
- tmux
- fish
- jujutsu

## OS Hosts

- OSX:
  - Hammerspoon
  - Kanata
  - Homebrew
  - Settings
- WSL:
  - interop
  - wezterm.terminfo
  - 1Password passthru

## Bootstrap

Install [Determinate Systems Installer](https://github.com/DeterminateSystems/nix-installer) or [WSL2 Nix](https://github.com/nix-community/NixOS-WSL)

WSL:
`sudo nixos-rebuild switch --flake github:evantravers/dotfiles#wsl`

Darwin:
- Install [homebrew](https://brew.sh/)
- `sudo nix run nix-darwin/nix-darwin-26.11#darwin-rebuild -- switch --flake github:evantravers/dotfiles#Theseus`

Use 1Password to configure SSH Agent for host

Droplet (DigitalOcean, reached through Rex over Tailscale, no public ports):
1. Create a one-time Tailscale auth key (tailnet needs MagicDNS and HTTPS certificates). Save it to `./extra/home/evantravers/.config/rex/tailscale-authkey`. Don't commit it.
2. Create an Ubuntu x86_64 droplet (2 GB RAM or more) with your SSH key.
3. Install NixOS, building on the droplet:
   ```
   nix run github:nix-community/nixos-anywhere -- \
     --flake .#droplet --build-on-remote \
     --extra-files ./extra --chown /home/evantravers/.config/rex 1000:100 \
     root@<ip>
   ```
   Then delete `./extra`.
4. After the reboot, Rex joins the tailnet as `droplet`. Add it as a Rex host and use `rex -S droplet`.

VM (NixOS desktop with niri + quickshell, in VMware Fusion on the Mac):
1. Build the installer ISO. It needs an aarch64-linux machine, such as the `nixos` machine in OrbStack, which can see this checkout at the same path:
   ```
   orb -m nixos env NIX_CONFIG='experimental-features = nix-command flakes' \
     nix shell nixpkgs/nixos-26.11#nix -c \
     nix build .#vm-installer-iso -o /tmp/vm-installer
   orb -m nixos bash -c 'cp -L /tmp/vm-installer/iso/*.iso "/Users/$USER/Downloads/"'
   ```
   The `nix shell` wrapper runs a newer Nix, because older ones can't open this repo (git's `relativeworktrees` extension). `NIX_CONFIG` turns on flakes for both Nix commands, because the OrbStack machine doesn't by default. Inside OrbStack, `~` is the Linux home folder, so the copy uses the Mac path.
   It's the stock minimal installer plus your SSH key and the VMware tools, so you can skip setting a password. (The stock aarch64 minimal ISO also works: set a root password with `sudo passwd` first.)
2. In Fusion, create a new VM from the ISO (Other Linux 6.x 64-bit Arm). Before first boot, open Settings: give it 4+ CPU cores and 8 GB RAM, a 64 GB disk, and turn on Display → "Accelerate 3D Graphics". Without 3D, niri draws with the CPU and feels slow.
3. In the installer console, run `lsblk` and check the disk is `nvme0n1`. If not, change `device` in `machines/vm.nix`. Find the IP with `ip a`.
4. From the Mac, install NixOS, building inside the VM:
   ```
   nix run github:nix-community/nixos-anywhere -- \
     --flake .#vm --build-on-remote root@<ip>
   ```
5. After it reboots, disconnect the ISO if it boots the installer again. Log in at the greeter as `evantravers` with password `nixos`, then change it with `passwd`.
6. Clone this repo to `~/src/github.com/evantravers/dotfiles` inside the VM and use `nh os switch` from then on.

## Update

`nh` knows where this checkout lives, so from anywhere:

WSL:
`nh os switch`
OR
`sudo nixos-rebuild switch --flake .`

Darwin:
`nh darwin switch`
OR
`sudo darwin-rebuild switch --flake .`

## Development

- `nix fmt` formats every Nix file (same settings as `jj fix`)
- `nix build .#wt` / `nix build .#jjc` build the packages in `pkgs/` on their own

## References
- Mainly copying mitchellm's incredible work, especially mksystem.nix
