"""NVAccel counters must follow the matching NVIDIA display function."""
import unittest

from serve.nvk_telemetry import NvkReader


def pci(vendor, address, entry, vram=8192, display=True):
    return {
        "vendor-id": vendor.to_bytes(4, "little"),
        "class-code": (0x30000 if display else 0x40300).to_bytes(4, "little"),
        "reg": (address << 8).to_bytes(4, "little"),
        "model": f"Card {entry}\0".encode(),
        "VRAM,totalMB": vram,
        "IORegistryEntryChildren": [{"IOClass": "NVAccel", "IORegistryEntryID": entry}],
    }


class NvkTelemetry(unittest.TestCase):
    def test_pci_filter_order_and_live_counter_attribution(self):
        devices = [pci(0x10DE, 0x200, 4), pci(0x8086, 0x10, 0),
                   pci(0x1002, 0x050, 1), pci(0x10DE, 0x80, 2, display=False),
                   pci(0x10DE, 0x100, 3, 10240)]
        readings = [
            {"IORegistryEntryID": 4, "PerformanceStatistics": {"Device Utilization %": 91, "VRAM Used Bytes": 512},
             "PerformanceStatisticsAccum": {"inUseVidMemoryBytes": 256}},
            {"IORegistryEntryID": 3, "PerformanceStatistics": {"Device Utilization %": 0, "Temperature(C)": 56},
             "PerformanceStatisticsAccum": {"inUseVidMemoryBytes": 4 * 1024**3}},
        ]

        def registry(name, depth):
            return devices if name == "IOPCIDevice" else readings

        target = NvkReader(0, registry)
        self.assertEqual(target.name(), "Card 3")
        self.assertEqual(target.read(), {
            "util": 0, "temp": 56, "power": None, "mem_used": 4 * 1024**3, "mem_total": 10 * 1024**3,
            "mem_used_scope": "graphics",
        })
        other = NvkReader(1, registry).read()
        self.assertEqual(other["util"], 91)
        self.assertEqual(other["mem_used"], 512)
        self.assertIsNone(other["mem_used_scope"])
        self.assertFalse(NvkReader(2, registry).ok())

    def test_missing_readings_are_unknown(self):
        def registry(name, depth):
            return [pci(0x10DE, 0x10, 4)] if name == "IOPCIDevice" else []

        target = NvkReader(0, registry)
        self.assertEqual(target.read(), {
            "mem_total": 8 * 1024**3, "mem_used": None, "util": None, "temp": None, "power": None,
            "mem_used_scope": None,
        })
