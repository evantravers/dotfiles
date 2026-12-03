# VMware Fusion guest fixes, shared by the VM and its installer ISO.
{
  virtualisation.vmware.guest.enable = true;

  # Fusion's NAT DNS server sends replies that glibc rejects, so lookups
  # fail. Ask public servers first.
  networking.networkmanager.insertNameservers = [
    "1.1.1.1"
    "8.8.8.8"
  ];
}
