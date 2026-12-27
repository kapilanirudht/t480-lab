# OSWE practice VMs

Creates KVM virtual machines with deliberately vulnerable, source-available web apps, on a network that cannot reach your home LAN or the internet.

| VM | Address | Memory | App | URL | Login | Good for |
|---|---|---|---|---|---|---|
| `attacker` | 10.66.66.10 | 4 GB | Python, netcat, all app sources | | | Writing exploits, catching shells |
| `php` | 10.66.66.11 | 3 GB | [TUDO](https://github.com/bmdyy/tudo) | `:8000` | admin / admin, user1 / user1 | Auth bypass, privilege escalation, RCE |
| `python` | 10.66.66.12 | 3 GB | [testr](https://github.com/bmdyy/testr) | `:5000` | invite only | XSS, code injection filter bypass |
| | | | [order](https://github.com/bmdyy/order) | `:5001` | | Blind SQL injection |
| `node` | 10.66.66.13 | 3 GB | [DVNA](https://github.com/appsecco/dvna) | `:9090` | register | Injection, deserialization |
| `java` | 10.66.66.14 | 3 GB | [java-sec-code](https://github.com/JoyChou93/java-sec-code) | `:8080` | admin / admin123 | Deserialization, SpEL, SSRF, XXE |
| `dotnet` | 10.66.66.15 | 3 GB | [DVCSharp API](https://github.com/appsecco/dvcsharp-api) | `:5000` | register | Deserialization, SQL injection, XXE |

All six together use about 19 GB of RAM. TUDO is the closest to an exam-style chain, so start there.

## What has been tested

| Tested | Not tested |
|---|---|
| `node`, `java` and `dotnet` app images build and answer requests in Docker | `php` and `python` app images (the test machine could not reach the Debian package mirror) |
| Network and firewall rules, with simulated VM, host and LAN | Creating real VMs, first boot, snapshot and reset (no KVM on the test machine) |
| The edit that moves a VM to the isolated network | A full `build` on a T480 |

Expect to fix something on the first real run. If a build stops, the script tells you which log to read.

## Set up

Do this on the T480, after the host setup in [../README.md](../README.md).

1. If you want to reach the VMs from another computer, first add that computer's SSH public key to `~/.ssh/authorized_keys` on the T480. Keys are copied into VMs when they are built.
2. Run:

```bash
cd practice-vms
sudo ./lab.sh init
sudo ./lab.sh build attacker php     # or: build all
sudo ./lab.sh up attacker php
sudo ./lab.sh verify
```

`build` needs internet. The apps are installed but not started until the VM has moved to the isolated network. Allow a minute or two after `up` for an app to answer.

## Everyday use

```bash
sudo ./lab.sh status
sudo ./lab.sh reset php               # back to the freshly built state
sudo ./lab.sh snapshot php halfway    # your own checkpoint
sudo RESET_TO=halfway ./lab.sh reset php
sudo ./lab.sh ssh attacker
sudo ./lab.sh down all
sudo ./lab.sh destroy php             # then build again for a new copy
```

A snapshot shuts the VM down briefly, then starts it again.

## Reach the lab from your own computer

Add this to `~/.ssh/config`, replacing the T480's address and your user names:

```
Host t480
    HostName 192.168.1.50
    User you

Host oswe-attacker
    HostName 10.66.66.10
Host oswe-php
    HostName 10.66.66.11
Host oswe-*
    User lab
    ProxyJump t480
```

Then `ssh oswe-attacker` works. To open an app in your browser or Burp, forward its port:

```bash
ssh -L 8000:10.66.66.11:8000 t480     # http://localhost:8000
```

## Read and debug the source

- On the `attacker` VM: `/home/lab/source/`.
- On each target: `/opt/oswe/src/`. This is the code the app was built from.
- On the host: `sudo ./lab.sh source all` copies it to `./source/`.

The published solutions are removed from all three. Get them from the project pages above when you are done.

- **PHP:** connect VS Code with Remote-SSH to `oswe-php`, open `/opt/oswe/src/tudo` and press F5 (Xdebug). The VM has no internet, so set `"remote.SSH.localServerDownload": "always"` in VS Code. Query log: `docker logs -f tudo-db`.
- **Java:** forward port 5005 (`ssh -L 5005:10.66.66.14:5005 t480`) and attach your IDE's remote debugger. This open debug port would itself give code execution, so leave it out of your exploit.
- **App logs:** on the target, `cd /opt/oswe && docker compose -p oswe logs -f`.

Editing the source on a target does not change the running app. Copy a changed file into the container with `docker compose -p oswe cp`, then restart that service. Rebuilding images does not work offline.

## Exploit practice

Run exploit scripts and listeners on the `attacker` VM. Reverse shells should call back to `10.66.66.10`. Targets cannot open connections to the T480 itself.

## How the isolation works

- The `oswe-lab` network has no `<forward>` element and no DNS.
- The host firewall table `inet oswe_lab` drops traffic from the lab to the host and anything crossing between the lab and other interfaces. It loads at boot.
- `up` refuses to start a VM attached to any other network.
- `sudo ./lab.sh verify` tries to reach the internet, your router and the host from inside each running VM. Run it after the first build and after any network change.

The host can still connect into the VMs, which is what SSH and port forwarding use. Do not add a second network card to a target, do not bridge `oswe-lab` to your LAN, and do not use SSH agent forwarding (`-A`) into a lab VM.

## Changing things

VM sizes and addresses are at the top of `lab.sh`. Each app is a folder in `targets/`, with a `sources` file pinning the commit and a `compose.yaml`. To add one, copy a folder and add the VM to `VMS` and `ORDER`. Do this before `init`, or remove the network first (`virsh net-destroy oswe-lab; virsh net-undefine oswe-lab`) and run `init` again.
