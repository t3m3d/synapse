#!/usr/bin/env python3
"""Copy the runtime libraries Synapse needs but KryptOS does not ship.

KryptOS aarch64 is a Wayland-only image without GTK3, the X11 client
libraries, or ALSA. A Gecko build links all three, so the aarch64 .kpkg carries
them in /opt/synapse/lib and the launcher prepends that directory to
LD_LIBRARY_PATH.

This resolves the ELF closure of the Synapse binary and libxul.so against a
KryptOS root and copies every library that root lacks from the build host. It
also forces cairo and libXcursor: KryptOS builds cairo without the X11/XCB
backends and ships a Wayland-native libXcursor shim, while GDK3 needs the real
ones.

Run on the same aarch64 distro that produced the Synapse build (the libraries
are taken from that host's /usr/lib/aarch64-linux-gnu).
"""

import argparse
import os
import shutil
import subprocess
import sys

GLIBC_CORE = {
    "libc.so.6", "libm.so.6", "libdl.so.2", "libpthread.so.0", "librt.so.1",
    "libresolv.so.2", "ld-linux-aarch64.so.1",
}

FORCED = ("libcairo.so.2", "libXcursor.so.1")


def needed(path):
    try:
        out = subprocess.check_output(["readelf", "-d", path], text=True,
                                      errors="ignore")
    except Exception:
        return []
    return [line.split("[", 1)[1].split("]", 1)[0]
            for line in out.splitlines()
            if "(NEEDED)" in line and "[" in line]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist", required=True,
                        help="extracted Synapse directory (contains synapse and libxul.so)")
    parser.add_argument("--kryptos-root", required=True,
                        help="KryptOS root filesystem to compare against")
    parser.add_argument("--out", required=True,
                        help="directory to copy the bundled libraries into")
    parser.add_argument("--host-lib", action="append", default=[],
                        help="host library directory (repeatable; default: "
                             "/usr/lib/aarch64-linux-gnu /lib/aarch64-linux-gnu /usr/lib)")
    args = parser.parse_args()

    host_roots = args.host_lib or [
        "/usr/lib/aarch64-linux-gnu", "/lib/aarch64-linux-gnu", "/usr/lib",
    ]
    base_roots = [
        os.path.join(args.kryptos_root, p) for p in (
            "usr/lib", "lib", "usr/lib64", "lib64", "usr/local/lib", "opt/lib",
        )
    ]

    def in_dist(name):
        path = os.path.join(args.dist, name)
        return path if os.path.exists(path) else None

    def in_base(name):
        for root in base_roots:
            path = os.path.join(root, name)
            if os.path.exists(path):
                return path
        return None

    def in_host(name):
        for root in host_roots:
            path = os.path.join(root, name)
            if os.path.exists(path):
                return path
        return None

    bundle = {}
    seen = set()
    missing = []
    queue = [os.path.join(args.dist, "synapse"),
             os.path.join(args.dist, "libxul.so")]

    for name in FORCED:
        path = in_host(name)
        if not path:
            sys.exit(f"cannot find {name} on the build host")
        bundle[name] = os.path.realpath(path)
        queue.append(os.path.realpath(path))

    while queue:
        current = queue.pop()
        for name in needed(current):
            if name in seen or name in GLIBC_CORE:
                continue
            seen.add(name)
            if in_dist(name) or in_base(name):
                continue
            path = in_host(name)
            if not path:
                missing.append(name)
                continue
            real = os.path.realpath(path)
            bundle[name] = real
            queue.append(real)

    if missing:
        sys.exit("unresolved libraries: " + " ".join(sorted(set(missing))))

    os.makedirs(args.out, exist_ok=True)
    total = 0
    for name in sorted(bundle):
        target = os.path.join(args.out, name)
        shutil.copyfile(bundle[name], target)
        os.chmod(target, 0o755)
        total += os.path.getsize(target)
        print(f"bundled {name}")
    print(f"count={len(bundle)} total={total / 1024 / 1024:.1f} MiB")


if __name__ == "__main__":
    main()
