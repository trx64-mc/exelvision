# SPDX-License-Identifier: GPL-3.0-or-later
"""The key tables of the Exelvision core (T353 D5, scenario S6): every EXL key channel (0-61, 45 is the joystick's down-left only) is reachable from the C64 matrix and
from the USB keyboard by label (AZERTY) and by position, and the generated files in the tree are what the generator makes now."""
import subprocess
import sys
import unittest
from pathlib import Path

CORE = Path(__file__).resolve().parents[1] / "cores" / "exelvision"
GENERATED = ("rtl/exelvision_c64map.v", "rtl/exelvision_usbmap.v", "sim/keys/c64map.exp", "sim/keys/usbmap.exp")


class KeymapTest(unittest.TestCase):
    def test_every_channel_reachable_and_files_current(self):
        before = {f: (CORE / f).read_bytes() for f in GENERATED}
        r = subprocess.run([sys.executable, "-I", str(CORE / "app/tools/gen_keymaps.py")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        for line in r.stdout.splitlines():
            if "reaches" in line:
                self.assertIn("61 of 61", line, line)
        for f in GENERATED:
            self.assertEqual((CORE / f).read_bytes(), before[f], f + " is not what gen_keymaps.py makes; run it and commit the result")


if __name__ == "__main__":
    unittest.main()
