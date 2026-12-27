#!/usr/bin/env bash
# Set up a ThinkPad T480 running Ubuntu Server 26.04 LTS as a KVM lab host.
# Safe to run more than once.
#
#   sudo ./setup.sh            install, configure, then verify
#   sudo ./setup.sh --verify   verify only, change nothing
#
# The user added to the libvirt and kvm groups is the one who ran sudo.
# Override with LAB_USER=name.
set -euo pipefail

LAB_USER="${LAB_USER:-${SUDO_USER:-}}"
LID_CONF=/etc/systemd/logind.conf.d/50-lab-lid.conf

PACKAGES=(
  # Firmware, microcode and laptop health
  linux-firmware intel-microcode fwupd thermald
  # Virtualisation
  qemu-system-x86 qemu-utils ovmf swtpm
  libvirt-daemon-system libvirt-daemon-config-network libvirt-clients virtinst
  # Remote access
  openssh-server
)

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

preflight() {
  [[ $EUID -eq 0 ]] || die "run with sudo"
  [[ -n $LAB_USER && $LAB_USER != root ]] || die "set LAB_USER to your normal user"
  id "$LAB_USER" >/dev/null 2>&1 || die "user '$LAB_USER' does not exist"
  local os
  os=$(. /etc/os-release && echo "$ID $VERSION_ID")
  [[ $os == "ubuntu 26.04" ]] || die "expected Ubuntu 26.04, found: $os"
}

install_packages() {
  log "Upgrading the system"
  export DEBIAN_FRONTEND=noninteractive
  # Keep config files you have edited instead of stopping to ask.
  local opts=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
  apt-get update
  apt-get "${opts[@]}" full-upgrade

  log "Installing firmware and virtualisation packages"
  apt-get "${opts[@]}" install "${PACKAGES[@]}"
}

configure_libvirt() {
  log "Enabling libvirt and its default NAT network"
  systemctl enable --now libvirtd
  virsh -c qemu:///system net-autostart default
  if ! grep -qx default < <(virsh -c qemu:///system net-list --name); then
    virsh -c qemu:///system net-start default
  fi

  log "Adding $LAB_USER to the libvirt and kvm groups"
  usermod -aG libvirt,kvm "$LAB_USER"
}

configure_lid() {
  log "Ignoring the lid switch"
  install -d -m 755 "${LID_CONF%/*}"
  cat >"$LID_CONF" <<'CONF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
CONF
  chmod 644 "$LID_CONF"
  systemctl reload systemd-logind ||
    echo "Could not reload logind; the lid setting applies after a reboot."
}

verify() {
  log "Verifying"
  local failed=0
  check() {
    local label=$1
    shift
    if "$@" >/dev/null 2>&1; then
      printf '  PASS  %s\n' "$label"
    else
      printf '  FAIL  %s\n' "$label"
      failed=1
    fi
  }
  in_group() { grep -qx "$1" < <(id -nG "$LAB_USER" | tr " " "\n"); }
  net_active() { grep -qx default < <(virsh -c qemu:///system net-list --name); }

  check "CPU virtualisation available (/dev/kvm)" test -e /dev/kvm
  check "libvirtd enabled" systemctl is-enabled libvirtd
  check "default network active" net_active
  check "$LAB_USER is in group libvirt" in_group libvirt
  check "$LAB_USER is in group kvm" in_group kvm
  check "$LAB_USER can reach qemu:///system" \
    runuser -u "$LAB_USER" -- virsh -c qemu:///system list
  check "lid switch ignored" grep -qx 'HandleLidSwitch=ignore' "$LID_CONF"

  log "virt-host-validate (warnings here are informational)"
  virt-host-validate qemu || true

  if [[ -f /var/run/reboot-required ]]; then
    echo
    echo "A reboot is required to finish the upgrade: sudo reboot"
  fi
  if ((failed)); then
    die "some checks failed (if /dev/kvm is missing, enable Intel VT-x in the BIOS)"
  fi
  echo
  echo "All checks passed. Log out and back in so the new groups apply."
}

main() {
  case "${1:-}" in
    "") preflight; install_packages; configure_libvirt; configure_lid; verify ;;
    --verify) preflight; verify ;;
    *) die "usage: sudo $0 [--verify]" ;;
  esac
}

main "$@"
