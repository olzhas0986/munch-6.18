#!/usr/bin/env python3
"""Let the stock bootloader apply the Android dtbo overlay to our device tree.

The bootloader applies the overlay from the dtbo partition to the DTB appended
to the boot image and gives up if a referenced label is missing. Android needs
that partition, so instead of erasing it we give every label an inert node under
/dtbo-sink, where the overlay's contents land without any effect.
"""
import subprocess
import sys

FIRST_PHANDLE = 0x10000


def dtc(args, data):
    return subprocess.run(["dtc", "-q", *args], input=data, check=True,
                          capture_output=True).stdout


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: add-dtbo-sink.py LABELS IN.dtb OUT.dtb")
    with open(sys.argv[1]) as f:
        labels = [line.strip() for line in f
                  if line.strip() and not line.startswith("#")]
    with open(sys.argv[2], "rb") as f:
        source = dtc(["-I", "dtb", "-O", "dts"], f.read()).decode()

    nodes = "".join(
        f"\t\tsink-{i} {{ phandle = <{FIRST_PHANDLE + i:#x}>; }};\n"
        for i in range(len(labels)))
    symbols = "".join(
        f'\t\t{label} = "/dtbo-sink/sink-{i}";\n'
        for i, label in enumerate(labels))
    source += (f"\n/ {{\n\tdtbo-sink {{\n{nodes}\t}};\n\n"
               f"\t__symbols__ {{\n{symbols}\t}};\n}};\n")

    with open(sys.argv[3], "wb") as f:
        f.write(dtc(["-I", "dts", "-O", "dtb"], source.encode()))


if __name__ == "__main__":
    main()
