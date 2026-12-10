import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(sys.platform == "win32", reason="uses the macOS Bash launcher")


@pytest.fixture
def package(tmp_path):
    bin_dir = tmp_path / "Strata package" / "bin"
    bin_dir.mkdir(parents=True)
    source = Path(__file__).resolve().parent / "macos-intel" / "strata-nvk"
    shutil.copy2(source, bin_dir / "strata-nvk")
    shutil.copy2(source, bin_dir / "strata-q4-lite")
    probe = bin_dir / "strata-nvk-device"
    probe.write_text(
        '#!/bin/bash\n[[ "$1" = "$EXPECTED_DEVICE" ]] || exit 5\nprintf "%s\\n" "$TEST_SM"\n'
    )
    probe.chmod(0o755)
    for sm in ("sm_86", "sm_120"):
        engine = bin_dir / f"strata-q4-lite-{sm}"
        engine.write_text(f'#!/bin/bash\nprintf "%s\\n" "{sm}" "$@"\n')
        engine.chmod(0o755)
    return bin_dir


def invoke(package, sm, expected_device, arguments, entry="strata-nvk"):
    return subprocess.run(
        [str(package / entry), *arguments],
        env={**os.environ, "TEST_SM": sm, "EXPECTED_DEVICE": expected_device},
        capture_output=True,
        text=True,
    )


@pytest.mark.parametrize(
    ("sm", "device", "arguments", "entry"),
    [
        ("sm_86", "0", ["--serve"], "strata-nvk"),
        ("sm_120", "1", ["--device", "1", "--mtp-q4-selftest"], "strata-q4-lite"),
        ("sm_120", "2", ["--device", "0", "--gpu", "2", "--serve"], "strata-nvk"),
    ],
)
def test_selects_requested_gpu_and_keeps_engine_arguments(package, sm, device, arguments, entry):
    result = invoke(package, sm, device, arguments, entry)
    assert result.returncode == 0, result.stderr
    assert result.stdout.splitlines() == [sm, *arguments]


@pytest.mark.parametrize("arguments", [
    ["--gpu-arch", "--device", "1"],
    ["--device", "1", "--gpu-arch"],
])
def test_reports_selected_architecture(package, arguments):
    result = invoke(package, "sm_120", "1", arguments)
    assert result.returncode == 0, result.stderr
    assert result.stdout.strip() == "sm_120"


def test_unsupported_gpu_reports_its_architecture(package):
    result = invoke(package, "sm_89", "0", ["--mtp-q4-selftest"])
    assert result.returncode != 0
    assert "reports sm_89" in result.stderr
    assert not result.stdout


def test_features_can_be_read_without_cuda(package):
    result = invoke(package, "unused", "invalid", ["--features"])
    assert result.returncode == 0, result.stderr
    assert result.stdout.splitlines() == ["sm_86", "--features"]
