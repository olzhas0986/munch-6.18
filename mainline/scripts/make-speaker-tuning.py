#!/usr/bin/env python3
"""Turn the phone's audio calibration into the file our kernel gives to the audio DSP.

The speaker protection runs in the phone's own DSP firmware. What it needs to know about
the speakers is in Qualcomm's calibration database (ACDB) on the vendor partition. The
result holds vendor data, so it is made on the spot and never committed.

Usage: make-speaker-tuning.py DIR OUTPUT
DIR holds Tutu_Speaker_cal.acdb and Tutu_Global_cal.acdb (vendor/etc/acdbdata/Tutu).
"""
import struct
import sys
from pathlib import Path

PLAYBACK_DEVICE = 10011     # SPKR_PHONE_SPKR_TUTU_STEREO_MI, Android's SND_DEVICE_OUT_SPEAKER
FEEDBACK_DEVICE = 102       # SPKR_PHONE_SPKR_TX_FB_PROT
PLAYBACK_MODULE = 0x1000b911
FEEDBACK_MODULE = 0x1000b912

PROP_AFE_TOPOLOGY = 0x13150         # of a device
PROP_CUSTOM_TOPOLOGIES = 0x132ac    # global, with instance ids
SERVICE_AFE = 2


def words(data):
    return struct.unpack(f"<{len(data) // 4}I", data[:len(data) // 4 * 4])


class Acdb:
    """Chunks of an 8 byte name, a size and data, after a 32 byte header."""

    def __init__(self, path):
        data, pos = path.read_bytes(), 0x20
        self.chunks = {}
        while pos + 12 <= len(data):
            name = data[pos:pos + 8].decode().strip()
            size, = struct.unpack_from("<I", data, pos + 8)
            self.chunks[name] = data[pos + 12:pos + 12 + size]
            pos += 12 + size

    def item(self, offset):
        pool = self.chunks["DATAPOOL"]
        size, = struct.unpack_from("<I", pool, offset)
        return pool[offset + 4:offset + 4 + size]

    def table(self, name, columns):
        data = words(self.chunks[name])
        return [data[1 + i * columns:1 + (i + 1) * columns] for i in range(data[0])]

    def afe_topology(self, device):
        for dev, prop, offset in self.table("DPROPLUT", 3):
            if (dev, prop) == (device, PROP_AFE_TOPOLOGY):
                return words(self.item(offset))[0]
        raise SystemExit(f"device {device} has no AFE topology")

    def afe_params(self, device, module):
        """Parameters of a module as the DSP takes them, see struct q6afe_param."""
        for dev, _rate, ids, items in self.table("AFEILUT0", 4):
            if dev == device:
                break
        else:
            raise SystemExit(f"device {device} has no AFE calibration")
        count, = struct.unpack_from("<I", self.chunks["AFEICDFT"], ids)
        out = b""
        for i in range(count):
            mod, instance, param = struct.unpack_from(
                "<III", self.chunks["AFEICDFT"], ids + 4 + 12 * i)
            offset, = struct.unpack_from("<I", self.chunks["AFEICDOT"], items + 4 + 4 * i)
            if mod != module:
                continue
            data = self.item(offset)
            data += bytes(-len(data) % 4)
            out += struct.pack("<IHHII", mod, instance, 0, param, len(data)) + data
        if not out:
            raise SystemExit(f"device {device} has no parameters for module {module:#x}")
        return out


def custom_topologies(acdb, wanted):
    """The definitions of the topologies we use, in the layout of the whole list."""
    for prop, offset in acdb.table("GPROPLUT", 2):
        if prop == PROP_CUSTOM_TOPOLOGIES:
            break
    else:
        raise SystemExit("no custom topologies")
    data = words(acdb.item(offset))
    found, pos = {}, 1
    for _ in range(data[0]):
        _version, topology, service, modules = data[pos:pos + 4]
        end = pos + 4 + 2 * modules
        if topology in wanted and service == SERVICE_AFE:
            found[topology] = data[pos:end]
        pos = end
    if set(found) != set(wanted):
        raise SystemExit("topologies are missing")
    out = [len(found)] + [word for entry in found.values() for word in entry]
    return struct.pack(f"<{len(out)}I", *out)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    source, output = Path(sys.argv[1]), Path(sys.argv[2])
    speaker = Acdb(source / "Tutu_Speaker_cal.acdb")
    rx_topology = speaker.afe_topology(PLAYBACK_DEVICE)
    tx_topology = speaker.afe_topology(FEEDBACK_DEVICE)
    topologies = custom_topologies(Acdb(source / "Tutu_Global_cal.acdb"),
                                   (rx_topology, tx_topology))
    rx_params = speaker.afe_params(PLAYBACK_DEVICE, PLAYBACK_MODULE)
    tx_params = speaker.afe_params(FEEDBACK_DEVICE, FEEDBACK_MODULE)
    header = struct.pack("<4s5I", b"QSPT", len(topologies), rx_topology, len(rx_params),
                         tx_topology, len(tx_params))
    output.write_bytes(header + topologies + rx_params + tx_params)
    print(f"{output}: topologies {rx_topology:#x} and {tx_topology:#x}, "
          f"{len(rx_params)} + {len(tx_params)} bytes of parameters")


if __name__ == "__main__":
    main()
