#!/usr/bin/env bash
# Isolated OSWE practice VMs on a KVM host. Run with sudo. See README.md.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LIBVIRT_DEFAULT_URI=qemu:///system

NET=oswe-lab
BRIDGE=virbr-oswe
SUBNET=10.66.66
IMAGES=/var/lib/libvirt/images/oswe
CONF=/etc/oswe-lab
IMAGE_URL=https://cloud-images.ubuntu.com/noble/current
IMAGE_NAME=noble-server-cloudimg-amd64.img
BUILD_TIMEOUT=3600

# name: last octet, memory (MiB), vCPUs, disk (GiB)
declare -A VMS=(
  [attacker]="10 4096 2 40"
  [php]="11 3072 2 25"
  [python]="12 3072 2 25"
  [node]="13 3072 2 25"
  [java]="14 3072 2 30"
  [dotnet]="15 3072 2 30"
)
ORDER=(attacker php python node java dotnet)

LAB_USER=${LAB_USER:-${SUDO_USER:-}}

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }

usage() {
  cat <<'USAGE'
usage: sudo ./lab.sh <command>
  init                      install tools, create the isolated network and firewall
  build <vm>...|all         create VMs (needs internet; apps are not started)
  up <vm>...|all            start VMs
  down <vm>...|all          shut VMs down
  reset <vm>...|all         go back to the 'clean' snapshot (RESET_TO=label for another)
  snapshot <vm> <label>     save the VM's current disk state
  status                    list VMs, addresses and snapshots
  ssh <vm> [command]        log in to a VM
  source <vm>...|all        copy app source to ./source/ for code review
  verify                    check that running VMs cannot reach your LAN or the internet
  destroy <vm>...|all       delete VMs and their disks
VMs: attacker php python node java dotnet
USAGE
}

dom() { echo "oswe-$1"; }
ip_of() { local o _; read -r o _ <<<"${VMS[$1]}"; echo "$SUBNET.$o"; }
mac_of() { local o _; read -r o _ <<<"${VMS[$1]}"; printf '52:54:00:66:66:%02x' "$o"; }
exists() { virsh dominfo "$(dom "$1")" >/dev/null 2>&1; }
running() { [[ $(virsh domstate "$(dom "$1")" 2>/dev/null) == running ]]; }
need_vm() { exists "$1" || die "$1 is not built yet: sudo ./lab.sh build $1"; }
user_home() { getent passwd "$LAB_USER" | cut -d: -f6; }
key_file() { echo "$(user_home)/.ssh/oswe_lab"; }

expand() {
  (($#)) || die "name at least one VM, or 'all'"
  if [[ $1 == all ]]; then printf '%s\n' "${ORDER[@]}"; return; fi
  local v
  for v in "$@"; do
    [[ -n $v && -n ${VMS[$v]:-} ]] || die "unknown VM '$v' (choose from: ${ORDER[*]})"
    echo "$v"
  done
}

network_xml() {
  local v
  cat <<XML
<network>
  <name>$NET</name>
  <bridge name='$BRIDGE' stp='on' delay='0'/>
  <!-- No <forward> element: isolated. DNS is off so lookups cannot leak upstream. -->
  <dns enable='no'/>
  <ip address='$SUBNET.1' netmask='255.255.255.0'>
    <dhcp>
$(for v in "${ORDER[@]}"; do echo "      <host mac='$(mac_of "$v")' name='$v' ip='$(ip_of "$v")'/>"; done)
    </dhcp>
  </ip>
</network>
XML
}

# A second barrier on top of libvirt's: VMs on the lab bridge can talk to each
# other and answer the host, but cannot start connections to it or go through it.
firewall_rules() {
  cat <<NFT
table inet oswe_lab
delete table inet oswe_lab
table inet oswe_lab {
  chain input {
    type filter hook input priority -10; policy accept;
    iifname "$BRIDGE" udp dport 67 accept
    iifname "$BRIDGE" ct state established,related accept
    iifname "$BRIDGE" drop
  }
  chain forward {
    type filter hook forward priority -10; policy accept;
    iifname "$BRIDGE" oifname != "$BRIDGE" drop
    oifname "$BRIDGE" iifname != "$BRIDGE" drop
  }
}
NFT
}

cmd_init() {
  log "Installing tools"
  DEBIAN_FRONTEND=noninteractive apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y \
    qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-daemon-config-network \
    libvirt-clients virtinst cloud-image-utils nftables git curl openssh-client
  systemctl enable --now libvirtd

  log "Loading the firewall"
  install -d -m 755 "$CONF"
  firewall_rules >"$CONF/firewall.nft"
  cat >/etc/systemd/system/oswe-lab-firewall.service <<UNIT
[Unit]
Description=Keep OSWE lab VMs off the LAN and internet
After=nftables.service
Before=libvirtd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f $CONF/firewall.nft

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable oswe-lab-firewall.service
  systemctl restart oswe-lab-firewall.service

  log "Creating the isolated network $NET ($SUBNET.0/24)"
  if ! virsh net-info "$NET" >/dev/null 2>&1; then
    network_xml >"$CONF/network.xml"
    virsh net-define "$CONF/network.xml"
  fi
  virsh net-autostart "$NET"
  virsh net-list --name | grep -qx "$NET" || virsh net-start "$NET"

  local key
  key=$(key_file)
  if [[ ! -f $key ]]; then
    log "Creating SSH key $key"
    install -d -m 700 -o "$LAB_USER" -g "$(id -gn "$LAB_USER")" "${key%/*}"
    runuser -u "$LAB_USER" -- ssh-keygen -q -t ed25519 -N '' -f "$key"
  fi
  log "Ready. Next: sudo ./lab.sh build attacker php"
}

firewall_loaded() { nft list table inet oswe_lab >/dev/null 2>&1; }

fetch_base_image() {
  install -d -m 755 "$IMAGES"
  [[ -f $IMAGES/base.qcow2 ]] && return
  log "Downloading the Ubuntu 24.04 cloud image"
  curl -fL --retry 3 -o "$IMAGES/$IMAGE_NAME" "$IMAGE_URL/$IMAGE_NAME"
  curl -fsSL --retry 3 "$IMAGE_URL/SHA256SUMS" | grep " \*\?$IMAGE_NAME\$" |
    (cd "$IMAGES" && sha256sum -c -) || die "image checksum mismatch"
  mv "$IMAGES/$IMAGE_NAME" "$IMAGES/base.qcow2"
}

# Script that runs once inside a new VM, while it still has internet access.
provision_script() {
  local v=$1
  echo '#!/bin/bash'
  echo 'set -euxo pipefail'
  echo 'export DEBIAN_FRONTEND=noninteractive'
  # Mirrors and registries time out now and then, so try downloads three times.
  echo 'retry() { local i; for i in 1 2; do "$@" && return; sleep 30; done; "$@"; }'
  echo 'retry apt-get update'
  if [[ $v == attacker ]]; then
    cat <<'SH'
retry apt-get install -y git python3-requests python3-bs4 netcat-openbsd socat curl jq tmux vim
for list in /opt/oswe/*.sources; do
  retry bash /opt/oswe/fetch-sources.sh "$list" /home/lab/source
done
chown -R lab:lab /home/lab/source
SH
    return
  fi
  cat <<'SH'
retry apt-get install -y git curl docker.io docker-compose-v2 docker-buildx
usermod -aG docker lab
retry bash /opt/oswe/fetch-sources.sh /opt/oswe/sources /opt/oswe/src
cd /opt/oswe
retry docker compose -p oswe pull --ignore-buildable
retry docker compose -p oswe build
cat >/etc/systemd/system/oswe-target.service <<'UNIT'
[Unit]
Description=OSWE practice target
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/opt/oswe
ExecStart=/usr/bin/docker compose -p oswe up -d --no-build --pull never

[Install]
WantedBy=multi-user.target
UNIT
systemctl enable oswe-target.service
SH
}

# cloud-init write_files entry carrying a file as base64.
embed() {
  printf '  - path: %s\n    encoding: b64\n    content: %s\n' "$2" "$(base64 -w0 "$1")"
}

make_seed() {
  local v=$1 work=$2 f k
  provision_script "$v" >"$work/provision.sh"
  {
    cat <<YAML
#cloud-config
hostname: $v
users:
  - name: lab
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    ssh_authorized_keys:
YAML
    # The lab key, plus the keys you already use to reach the host (for ssh -J).
    for k in "$(key_file).pub" "$(user_home)/.ssh/authorized_keys"; do
      if [[ -f $k ]]; then
        { grep -E '^(ssh|ecdsa|sk)-' "$k" || true; } | sed 's/^/      - /'
      fi
    done
    echo 'write_files:'
    embed "$work/provision.sh" /opt/oswe/provision.sh
    embed "$HERE/fetch-sources.sh" /opt/oswe/fetch-sources.sh
    if [[ $v == attacker ]]; then
      for f in "$HERE"/targets/*/sources; do
        k=${f%/*}
        embed "$f" "/opt/oswe/${k##*/}.sources"
      done
    else
      for f in "$HERE/targets/$v"/*; do
        embed "$f" "/opt/oswe/${f##*/}"
      done
    fi
    cat <<'YAML'
runcmd:
  - [bash, -c, "bash /opt/oswe/provision.sh >/var/log/oswe-provision.log 2>&1 && touch /etc/cloud/cloud-init.disabled && poweroff || touch /var/tmp/oswe-failed"]
YAML
  } >"$work/user-data"
  printf 'instance-id: %s\nlocal-hostname: %s\n' "$(dom "$v")" "$v" >"$work/meta-data"
  # Match by interface name so the same config works after the network is swapped.
  printf 'version: 2\nethernets:\n  lab:\n    match: {name: "en*"}\n    dhcp4: true\n' >"$work/network-config"
  cloud-localds -N "$work/network-config" "$IMAGES/$v-seed.iso" "$work/user-data" "$work/meta-data"
}

# During a build the VM is on the default network, where its address is not fixed.
build_ip() {
  virsh domifaddr "$(dom "$1")" 2>/dev/null | awk '/ipv4/ && !n++ {sub("/.*", "", $4); print $4}'
}

build_one() {
  local v=$1 _ mem cpus disk work ip waited=0
  if exists "$v"; then log "$v already exists, skipping (destroy it to rebuild)"; return; fi
  read -r _ mem cpus disk <<<"${VMS[$v]}"
  virsh net-list --name | grep -qx default || virsh net-start default

  log "Building $v (internet on, apps not started)"
  work=$(mktemp -d)
  make_seed "$v" "$work"
  rm -rf "${work:?}"
  qemu-img create -q -f qcow2 -F qcow2 -b "$IMAGES/base.qcow2" "$IMAGES/$v.qcow2" "${disk}G"
  virt-install --name "$(dom "$v")" --memory "$mem" --vcpus "$cpus" --import \
    --osinfo ubuntu24.04 --graphics none --noautoconsole \
    --disk "path=$IMAGES/$v.qcow2" --disk "path=$IMAGES/$v-seed.iso,device=cdrom" \
    --network "network=default,mac=$(mac_of "$v")"

  log "Waiting for $v to finish and power off (often 5 to 20 minutes)"
  while [[ $(virsh domstate "$(dom "$v")") != "shut off" ]]; do
    sleep 10
    waited=$((waited + 10))
    ip=$(build_ip "$v") || ip=""
    if [[ -n $ip ]] && ssh_to "$ip" test -e /var/tmp/oswe-failed </dev/null 2>/dev/null; then
      ssh_to "$ip" sudo tail -n 30 /var/log/oswe-provision.log </dev/null >&2 || true
      die "$v failed to build (end of its log is above). It is still running; read the rest with
  ssh -i $(key_file) lab@$ip sudo less /var/log/oswe-provision.log
then run: sudo ./lab.sh destroy $v"
    fi
    if ((waited >= BUILD_TIMEOUT)); then
      virsh domifaddr "$(dom "$v")" || true
      die "$v did not finish. Log in to the address above with
  ssh -i $(key_file) lab@ADDRESS sudo tail -50 /var/log/oswe-provision.log
then run: sudo ./lab.sh destroy $v"
    fi
  done

  log "Moving $v to the isolated network and taking the 'clean' snapshot"
  virt-xml "$(dom "$v")" --remove-device --disk device=cdrom
  virt-xml "$(dom "$v")" --edit --network "network=$NET"
  rm -f "$IMAGES/$v-seed.iso"
  virsh snapshot-create-as "$(dom "$v")" clean "Freshly built"
}

cmd_build() {
  if ! firewall_loaded || ! virsh net-info "$NET" >/dev/null 2>&1; then
    die "run: sudo ./lab.sh init"
  fi
  fetch_base_image
  local v
  for v in "$@"; do build_one "$v"; done
}

# Refuse to start a target that is not contained.
assert_isolated() {
  local nets
  nets=$(virsh domiflist "$(dom "$1")" | awk 'NR>2 && NF {print $3}')
  [[ $nets == "$NET" ]] || die "$1 is attached to '$nets', not only '$NET' (unfinished build? destroy and rebuild)"
}

start_one() {
  need_vm "$1"
  assert_isolated "$1"
  firewall_loaded || die "lab firewall is not loaded: sudo systemctl restart oswe-lab-firewall"
  virsh net-list --name | grep -qx "$NET" || virsh net-start "$NET"
  running "$1" || virsh start "$(dom "$1")" >/dev/null
  log "$1 is up at $(ip_of "$1")"
}

stop_one() {
  need_vm "$1"
  running "$1" || return 0
  virsh shutdown "$(dom "$1")" >/dev/null
  for _ in {1..60}; do
    running "$1" || return 0
    sleep 2
  done
  virsh destroy "$(dom "$1")" >/dev/null
}

reset_one() {
  local v=$1 label=${RESET_TO:-clean} was_running=0
  need_vm "$v"
  virsh snapshot-info "$(dom "$v")" "$label" >/dev/null || die "$v has no snapshot '$label'"
  if running "$v"; then
    was_running=1
    virsh destroy "$(dom "$v")" >/dev/null
  fi
  virsh snapshot-revert "$(dom "$v")" "$label"
  log "$v reset to '$label'"
  if ((was_running)); then start_one "$v"; fi
}

# Snapshots are taken powered off: smaller, and they restore reliably.
cmd_snapshot() {
  local v=$1 label=$2 was_running=0
  need_vm "$v"
  if running "$v"; then was_running=1; stop_one "$v"; fi
  virsh snapshot-create-as "$(dom "$v")" "$label"
  if ((was_running)); then start_one "$v"; fi
}

cmd_status() {
  local v state snaps
  printf '%-9s %-14s %-10s %s\n' VM ADDRESS STATE SNAPSHOTS
  for v in "${ORDER[@]}"; do
    state="not built" snaps=""
    if exists "$v"; then
      state=$(virsh domstate "$(dom "$v")")
      snaps=$(virsh snapshot-list "$(dom "$v")" --name | xargs)
    fi
    printf '%-9s %-14s %-10s %s\n' "$v" "$(ip_of "$v")" "$state" "$snaps"
  done
}

ssh_to() {
  local ip=$1
  shift
  # Host keys change on every rebuild, and the bridge is local to this machine.
  runuser -u "$LAB_USER" -- ssh -i "$(key_file)" -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 \
    "lab@$ip" "$@"
}

vm_ssh() {
  local v=$1
  shift
  ssh_to "$(ip_of "$v")" "$@"
}

cmd_source() {
  local v out="$HERE/source"
  install -d "$out"
  for v in "$@"; do
    [[ $v == attacker ]] && continue
    bash "$HERE/fetch-sources.sh" "$HERE/targets/$v/sources" "$out"
  done
  chown -R "$LAB_USER": "$out"
  log "Source is in $out"
}

# Runs inside a VM. Every probe should FAIL; a success is a leak.
probe_script() {
  local lan_ip=$1 router=$2
  cat <<SH
leak=0
try() { if timeout 4 "\${@:2}" >/dev/null 2>&1; then echo "  LEAK  \$1"; leak=1; else echo "  ok    blocked: \$1"; fi; }
try "internet ping" ping -c1 -W2 1.1.1.1
try "internet TCP" bash -c '</dev/tcp/1.1.1.1/443'
try "DNS lookup" getent hosts example.com
try "home router" ping -c1 -W2 $router
try "host LAN address, SSH" bash -c '</dev/tcp/$lan_ip/22'
try "host lab address, SSH" bash -c '</dev/tcp/$SUBNET.1/22'
echo probe-done
exit \$leak
SH
}

cmd_verify() {
  local v router lan_ip out rc failed=0 checked=0
  read -r router lan_ip < <(ip -4 route get 1.1.1.1 |
    awk '{for (i=1;i<NF;i++) {if ($i=="via") r=$(i+1); if ($i=="src") s=$(i+1)}} END {print r, s}')
  [[ -n $router && -n $lan_ip ]] || die "could not find your router; is the host online?"
  firewall_loaded || die "lab firewall is not loaded"
  for v in "${ORDER[@]}"; do
    running "$v" || continue
    assert_isolated "$v"
    echo "$v:"
    checked=$((checked + 1))
    rc=0
    out=$(probe_script "$lan_ip" "$router" | vm_ssh "$v" bash -s) || rc=$?
    { grep -v probe-done <<<"$out"; } || true
    if [[ $out != *probe-done ]]; then
      echo "  could not run the check (still booting?)"
      failed=1
    elif ((rc)); then
      failed=1
    fi
  done
  ((checked)) || die "no VMs are running"
  ((failed == 0)) || die "isolation check failed"
  log "All running VMs are contained"
}

destroy_one() {
  local v=$1
  if exists "$v"; then
    if running "$v"; then virsh destroy "$(dom "$v")" >/dev/null; fi
    virsh undefine "$(dom "$v")" --snapshots-metadata
  fi
  rm -f "$IMAGES/$v.qcow2" "$IMAGES/$v-seed.iso"
}

main() {
  local cmd=${1:-}
  if [[ -z $cmd || $cmd == -h || $cmd == --help ]]; then usage; return; fi
  shift
  [[ $EUID -eq 0 ]] || die "run with sudo"
  [[ -n $LAB_USER && $LAB_USER != root ]] || die "set LAB_USER to your normal user"

  local out v list
  case $cmd in
    init) cmd_init ;;
    status) cmd_status ;;
    verify) cmd_verify ;;
    ssh)
      (($#)) || die "usage: sudo ./lab.sh ssh <vm> [command]"
      v=$1
      shift
      expand "$v" >/dev/null
      need_vm "$v"
      vm_ssh "$v" "$@"
      ;;
    snapshot)
      (($# == 2)) || die "usage: sudo ./lab.sh snapshot <vm> <label>"
      expand "$1" >/dev/null
      cmd_snapshot "$1" "$2"
      ;;
    build | up | down | reset | source | destroy)
      out=$(expand "$@") || exit 1
      mapfile -t list <<<"$out"
      case $cmd in
        build) cmd_build "${list[@]}" ;;
        source) cmd_source "${list[@]}" ;;
        up) for v in "${list[@]}"; do start_one "$v"; done ;;
        down) for v in "${list[@]}"; do stop_one "$v"; done ;;
        reset) for v in "${list[@]}"; do reset_one "$v"; done ;;
        destroy) for v in "${list[@]}"; do destroy_one "$v"; done ;;
      esac
      ;;
    *) usage; die "unknown command '$cmd'" ;;
  esac
}

main "$@"
