# T480 OSWE lab host

Turns a ThinkPad T480 (i7-8650U, 32 GB RAM) with Ubuntu Server 26.04 LTS into a KVM host for practice VMs.

## Before you start

- In the BIOS (F1 at boot), enable **Intel Virtualization Technology** under Security > Virtualization.
- Install Ubuntu Server and create a normal user. Plug in power and a network cable.

## Run

```bash
git clone https://github.com/kapilanirudht/t480-lab.git
cd t480-lab
sudo ./setup.sh
sudo reboot
sudo ./setup.sh --verify
```

The script is safe to run again. It:

1. Runs a full system upgrade.
2. Installs firmware, Intel microcode, `fwupd`, `thermald`, QEMU, libvirt, `virtinst`, UEFI firmware, a software TPM and SSH.
3. Enables libvirt and its default NAT network (`192.168.122.0/24`).
4. Adds your user to the `libvirt` and `kvm` groups.
5. Makes closing the lid do nothing.
6. Checks the result and prints PASS or FAIL for each item.

## Not done for you

- **BIOS and device firmware updates.** Flashing is your call. On AC power: `sudo fwupdmgr refresh && sudo fwupdmgr get-updates`, then `sudo fwupdmgr update`.
- **NVIDIA MX150**, if your T480 has one. The host does not need it.

## Keep vulnerable VMs contained

Practice targets are deliberately vulnerable. The default NAT network blocks connections from your LAN into them, but they can still connect out to your LAN and the internet. For targets you do not trust, use a libvirt network with no `<forward>` element, and do not bridge them to your home network.

[practice-vms/](practice-vms/README.md) creates such a network, with vulnerable practice apps, snapshots and reset.
