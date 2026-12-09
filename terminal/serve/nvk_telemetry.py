"""NVIDIA GPU monitoring from the NVAccel IORegistry service on Intel macOS."""
from __future__ import annotations

from functools import lru_cache
import plistlib
import subprocess


def _registry(kind: str, depth: int) -> list:
    try:
        data = subprocess.check_output(
            ["/usr/sbin/ioreg", "-a", "-l", "-r", "-c", kind, "-d", str(depth)],
            stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3,
        )
        entries = plistlib.loads(data)
        return entries if isinstance(entries, list) else []
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError):
        return []


def _number(value):
    return int.from_bytes(value, "little") if isinstance(value, bytes) else value


def _cards(entries: list) -> list:
    devices = []
    for pci in entries:
        if _number(pci.get("vendor-id")) != 0x10DE or _number(pci.get("class-code", 0)) >> 16 != 3:
            continue
        model = pci.get("model")
        if isinstance(model, bytes):
            model = model.rstrip(b"\0").decode("utf-8", errors="replace")
        vram = _number(pci.get("VRAM,totalsize"))
        if not vram:
            mib = _number(pci.get("VRAM,totalMB"))
            vram = mib * 1048576 if mib else None
        reg = pci.get("reg", b"")
        address = int.from_bytes(reg[:4], "little") >> 8 & 0xFFFF
        for child in pci.get("IORegistryEntryChildren", []):
            if ((child.get("IOClass") or child.get("IORegistryEntryName")) == "NVAccel"
                and child.get("IORegistryEntryID") is not None):
                devices.append((address, child["IORegistryEntryID"], model, vram))
    return sorted(set(devices), key=lambda card: (card[0], card[1]))


@lru_cache(maxsize=1)
def _installed_cards() -> list:
    return _cards(_registry("IOPCIDevice", 2))


class NvkReader:
    """Read NVIDIA PCI identity and counters from the matching accelerator instance."""

    def __init__(self, index=0, registry=None):
        self._registry = registry or _registry
        cards = _installed_cards() if registry is None else _cards(registry("IOPCIDevice", 2))
        self.card = cards[index] if 0 <= index < len(cards) else None
        self.vram_total = self.card[3] if self.card else None

    def ok(self):
        return self.card is not None

    def name(self):
        return self.card[2] if self.card else None

    def read(self):
        if not self.card:
            return {}
        sample = next((r for r in self._registry("NVAccel", 1)
                       if r.get("IORegistryEntryID") == self.card[1]), {})
        stats = sample.get("PerformanceStatistics") or {}
        accum = sample.get("PerformanceStatisticsAccum") or {}

        def stat(*names):
            for name in names:
                for source in (stats, accum):
                    value = source.get(name)
                    if isinstance(value, (int, float)) and value >= 0:
                        return value
            return None

        mem_used = stat("VRAM Used Bytes", "Used VRAM (Bytes)")
        graphics_only = mem_used is None
        if graphics_only:
            mem_used = stat("inUseVidMemoryBytes")
        return {
            "mem_total": self.vram_total,
            "mem_used": mem_used,
            "mem_used_scope": "graphics" if graphics_only and mem_used is not None else None,
            "util": stat("GPU Core Utilization %", "Device Utilization %"),
            "temp": stat("GPU Temperature(C)", "Temperature(C)"),
            "power": stat("GPU Power(W)", "GPU Board Power(W)"),
        }
