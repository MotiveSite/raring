#!/usr/bin/env python3
"""Pure parser regressions: no simulator, data or signing key needed."""
import importlib.util
from pathlib import Path
import unittest
import tempfile
from PIL import Image

spec = importlib.util.spec_from_file_location("matrix", Path(__file__).with_name("watch-matrix.py"))
matrix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(matrix)


class MatrixLogTests(unittest.TestCase):
    def setUp(self):
        self.a = (matrix.KEYS.index("hr"), 0, 0, matrix.VARIANTS.index("present"))
        self.b = (matrix.KEYS.index("bb"), 1, 1, matrix.VARIANTS.index("missing"))
        self.retry = """MATRIX 0 bb 1 light missing pair
STATS 0 12 80000 46000
BOX 0 --|132,126,164,159
PLACED 0 1:132-230:126-164
ZONES 0 181,145=bb
MATRIX DONE
"""

    def test_subset_retry_keeps_identity_when_first_log_incomplete(self):
        # The first process dies before MATRIX DONE. On resume only the retry
        # survives, but its index 0 denotes B rather than original batch A.
        records = matrix.parse(self.retry, [self.a, self.b], {0: Path("bb.png")})
        self.assertNotIn(self.a, records)
        self.assertEqual(records[self.b]["shot"], "bb.png")
        self.assertEqual(records[self.b]["used"], 80000)
        self.assertEqual(records[self.b]["boxes"][0][0], "--")
        self.assertEqual(records[self.b]["zones"], [[181, 145, "bb"]])

    def test_live_retry_has_same_identity(self):
        self.assertEqual(matrix.parse(self.retry, [self.b], {}),
                         matrix.parse(self.retry, [self.a, self.b], {}))

    def test_hidden_case_needs_no_screenshot(self):
        text = "MATRIX 0 bb 1 light missing hidden\nMATRIX DONE\n"
        record = matrix.parse(text, [self.a, self.b], {})[self.b]
        self.assertEqual(record["mode"], "hidden")
        self.assertIsNone(record["shot"])

    def test_blank_capture_is_not_a_drawn_case(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'frame.png'
            frame = Image.new('RGB', (260, 260), '#dddddd')
            frame.save(path)
            self.assertFalse(matrix.usable_shot(path))
            # Bezel/window decoration alone is not face ink.
            frame.putpixel((2, 2), (0, 0, 0)); frame.save(path)
            self.assertFalse(matrix.usable_shot(path))
            frame.putpixel((130, 100), (0, 0, 0)); frame.save(path)
            self.assertTrue(matrix.usable_shot(path))
            self.assertFalse(matrix.usable_shot(Path(directory) / 'absent.png'))

    def test_outside_batch_rejected(self):
        with self.assertRaises(ValueError):
            matrix.parse(self.retry, [self.a], {})

    def test_resume_and_live_rows_have_identical_results(self):
        text = "MATRIX 0 hr 0 dark present pair\nSTATS 0 9 81000 45000\nMATRIX DONE\n"
        resumed = matrix.parse(text, [self.a, self.b], {0: Path("hr.png")})
        resumed.update(matrix.parse(self.retry, [self.a, self.b], {0: Path("bb.png")}))
        live = matrix.parse(text, [self.a, self.b], {0: Path("hr.png")})
        live.update(matrix.parse(self.retry, [self.b], {0: Path("bb.png")}))
        self.assertEqual(resumed, live)


if __name__ == "__main__":
    unittest.main()
