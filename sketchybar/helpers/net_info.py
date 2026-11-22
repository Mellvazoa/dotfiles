#!/usr/bin/env python3
from concurrent.futures import ThreadPoolExecutor
import re
import subprocess
import sys


def _fetch_ip(iface=None):
    cmd = ["curl", "-s", "--max-time", "1.0"]
    if iface:
        cmd.extend(["--interface", iface])
    cmd.append("https://api.ipify.org")
    try:
        out = subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL).strip()
        return out if out else "N/A"
    except Exception:
        return "N/A"


def main():
    iface = sys.argv[1] if len(sys.argv) > 1 else "en0"
    ssid = "N/A"
    lan_ip = "N/A"
    try:
        out = subprocess.check_output(["ipconfig", "getsummary", iface], text=True)
        m = re.search(r"\bSSID\s*:\s*(.+)", out)
        if m:
            cand = m.group(1).strip()
            if cand and cand != "<redacted>":
                ssid = cand
        m_ip = re.search(r"Addresses\s*:\s*<array>\s*\{\s*0\s*:\s*([0-9.]+)", out)
        if m_ip:
            lan_ip = m_ip.group(1).strip()
    except Exception:
        pass

    with ThreadPoolExecutor(max_workers=2) as pool:
        f_direct = pool.submit(_fetch_ip, iface)
        f_routed = pool.submit(_fetch_ip, None)
        direct_ip = f_direct.result()
        routed_ip = f_routed.result()

    vpn_ip = "Disconnected"
    pub_ip = direct_ip if direct_ip != "N/A" else routed_ip

    if routed_ip != "N/A" and direct_ip != "N/A":
        if routed_ip != direct_ip:
            pub_ip = direct_ip
            vpn_ip = routed_ip
        else:
            pub_ip = routed_ip
            vpn_ip = "Disconnected"
    elif routed_ip != "N/A":
        pub_ip = routed_ip
        vpn_ip = "Disconnected"

    print(f"{ssid}|{lan_ip}|{pub_ip}|{vpn_ip}")


if __name__ == "__main__":
    main()
