"""Render PF exceptions from the local daemon without persisting tailnet data."""
import ipaddress
import json
import re
import subprocess
import sys


def address(value):
    ip = ipaddress.ip_address(value)
    pool = "100.64.0.0/10" if ip.version == 4 else "fd7a:115c:a1e0::/48"
    if not isinstance(value, str) or "%" in value or ip not in ipaddress.ip_network(pool):
        raise ValueError("Unexpected Tailscale address")
    return ip


def rules(status, interfaces):
    me = status["Self"]
    owner = me["UserID"]
    if (status["BackendState"] != "Running" or not me["Online"] or not owner
            or me.get("Tags") or me.get("Expired")):
        return []

    # Require the actual assigned address on a unique point-to-point tunnel.
    # utun numbers can change between boots. Never match a whole VPN range.
    local = {ip.version: ip for ip in map(address, me["TailscaleIPs"])}
    found = set()
    current = None
    for line in interfaces.splitlines():
        if line and not line[0].isspace():
            current = line.split(":", 1)[0]
        elif current and re.fullmatch(r"utun[0-9]+", current):
            fields = line.split()
            if len(fields) >= 2 and fields[0] in ("inet", "inet6"):
                ip = ipaddress.ip_address(fields[1].split("%")[0])
                if ip in local.values():
                    found.add((current, ip))
    if len({name for name, _ in found}) != 1 or {ip for _, ip in found} != set(local.values()):
        return []
    interface = next(iter(found))[0]
    peers = {address(ip) for peer in status["Peer"].values()
             if peer.get("UserID") == owner and not peer.get("Tags")
             and not peer.get("Expired") and not peer.get("ShareeNode")
             for ip in peer["TailscaleIPs"]}
    result = []
    for src in sorted(peers, key=lambda ip: (ip.version, int(ip))):
        dst = local.get(src.version)
        if dst is None or src == dst:
            continue
        family = "inet" if src.version == 4 else "inet6"
        for proto, port in (("tcp", "5900"), ("udp", "5900:5902")):
            result.append(f"pass in quick on {interface} {family} proto {proto} "
                          f"from {src} to {dst} port {port} no state label \"mini-peer-{proto}\"")
    return result


if __name__ == "__main__":
    try:
        status = subprocess.check_output(
            [sys.argv[1], "--socket=/var/run/tailscaled.socket", "status", "--json"], timeout=5)
        interfaces = subprocess.check_output(["/sbin/ifconfig", "-a"], text=True, timeout=5)
        passes = rules(json.loads(status), interfaces)
    except (OSError, subprocess.SubprocessError, AttributeError, KeyError, TypeError, ValueError):
        sys.exit("Cannot determine private desktop peers")
    if not passes:
        sys.exit("No verified private desktop peers")
    print("\n".join(passes))
