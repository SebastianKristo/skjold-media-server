#!/usr/bin/env python3
"""Kort sammendrag av en krasjrapport (.ips) fra macOS: unntaket, tråden som krasjet og rammene, med fil og linje
for appens egen kode (atos mot dSYM-ene i bygget). Bruk: krasj.py <rapport.ips> [mappe med dSYM-er]"""
import glob
import json
import os
import subprocess
import sys


def les(path):
    text = open(path, encoding="utf-8", errors="replace").read()
    first, _, rest = text.partition("\n")
    try:
        return json.loads(first), json.loads(rest)
    except json.JSONDecodeError:
        print(text[:6000])
        return None, None


def finn_dsym(dsym_dir, image_name):
    for d in glob.glob(os.path.join(dsym_dir or "", "**", "*.dSYM"), recursive=True):
        dwarf = os.path.join(d, "Contents", "Resources", "DWARF", image_name)
        if os.path.exists(dwarf):
            return dwarf
    return None


def main():
    path = sys.argv[1]
    dsym_dir = sys.argv[2] if len(sys.argv) > 2 else ""
    head, body = les(path)
    if body is None:
        return
    print("App:", head.get("app_name"), head.get("app_version"), "build", head.get("build_version"),
          "| macOS", head.get("os_version"))
    print("Unntak:", json.dumps(body.get("exception")))
    if body.get("termination"):
        print("Avslutning:", json.dumps(body.get("termination")))
    if body.get("asi"):
        print("Melding fra appen (asi):", json.dumps(body.get("asi"), ensure_ascii=False)[:3000])
    if body.get("ktriageinfo"):
        print("ktriage:", body.get("ktriageinfo"))
    images = body.get("usedImages", [])
    threads = body.get("threads", [])
    faulting = body.get("faultingThread", 0)
    for idx, thread in enumerate(threads):
        if idx != faulting:
            continue
        print(f"Tråd {idx} krasjet: navn={thread.get('name')!r} kø={thread.get('queue')!r}")
        for n, frame in enumerate(thread.get("frames", [])[:60]):
            image = images[frame.get("imageIndex", 0)] if frame.get("imageIndex", -1) < len(images) else {}
            name = image.get("name", "?")
            symbol = frame.get("symbol", "")
            where = ""
            if frame.get("sourceFile"):
                where = f" ({frame.get('sourceFile')}:{frame.get('sourceLine')})"
            elif name.startswith("Skjold"):
                dwarf = finn_dsym(dsym_dir, name)
                if dwarf and "base" in image:
                    addr = image["base"] + frame.get("imageOffset", 0)
                    try:
                        out = subprocess.run(["atos", "-o", dwarf, "-l", hex(image["base"]), hex(addr)],
                                             capture_output=True, text=True, timeout=30).stdout.strip()
                        where = f" ← {out}"
                    except Exception as error:  # noqa: BLE001
                        where = f" (atos feilet: {error})"
            print(f"  {n:2d} {name:28s} {symbol}+{frame.get('symbolLocation', 0)}{where}")
    # Siste unntaksmelding (fatalError, preconditions) står ofte i «asi» eller i trådnavnet.
    if body.get("lastExceptionBacktrace"):
        print("Siste unntak (lastExceptionBacktrace):")
        for n, frame in enumerate(body["lastExceptionBacktrace"][:40]):
            image = images[frame.get("imageIndex", 0)] if frame.get("imageIndex", -1) < len(images) else {}
            print(f"  {n:2d} {image.get('name', '?'):28s} {frame.get('symbol', '')}")


if __name__ == "__main__":
    main()
