import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import ci_compiled  # noqa: E402

# Lines from real runs: the push of #22 (48077110292), which recompiled, and the push of #26 (48067472784), which did not.
RECOMPILED_CORE = [
    "[0/2] Write swift-version-1977FEB4D2752686.txt\n",
    "[4/12] Compiling KoeCore AudioRing.swift\n",
    "[12/16] Compiling KoeCore Session.swift\n",
    "[18/49] Compiling KoeCoreTests MediaPauseTests.swift\n",
    "Build complete! (59.77s)\n",
]
RECOMPILED_APP = [
    "[1/1] Compiling plugin GenerateManual\n",
    "[2/2] Compiling plugin GenerateDoccReference\n",
    "[20/63] Compiling Koe AttachmentList.swift\n",
    "Build complete! (43.20s)\n",
]
NOTHING = [
    "[1/1] Compiling plugin GenerateManual\n",
    "[2/2] Compiling plugin GenerateDoccReference\n",
    "[0/2] Write swift-version-1977FEB4D2752686.txt\n",
    "Build complete! (0.21s)\n",
]
PACKAGES_ONLY = [
    "[9/48] Compiling MachTaskSelfWrapper MachTaskSelf.c\n",
    "[86/144] Compiling ArgmaxCore HubWrapper.swift\n",
]


class CompiledTests(unittest.TestCase):
    def test_core_recompiling_its_sources_counts(self):
        self.assertTrue(ci_compiled.compiled(RECOMPILED_CORE, ["KoeCore", "KoeCoreTests"]))

    def test_only_the_tests_recompiling_counts(self):
        self.assertTrue(ci_compiled.compiled(RECOMPILED_CORE[3:], ["KoeCore", "KoeCoreTests"]))

    def test_the_app_target_recompiling_counts(self):
        self.assertTrue(ci_compiled.compiled(RECOMPILED_APP, ["Koe", "KoeCore"]))

    def test_plugin_lines_never_count(self):
        self.assertFalse(ci_compiled.compiled(NOTHING, ["Koe", "KoeCore"]))

    def test_packages_do_not_count(self):
        self.assertFalse(ci_compiled.compiled(PACKAGES_ONLY, ["Koe", "KoeCore"]))

    def test_a_target_name_must_match_whole(self):
        self.assertFalse(ci_compiled.compiled(["[3/9] Compiling KoeCoreTests A.swift\n"], ["Koe", "KoeCore"]))
        self.assertFalse(ci_compiled.compiled(["[3/9] Compiling KoeCore A.swift\n"], ["Koe"]))

    def test_an_empty_log_compiled_nothing(self):
        self.assertFalse(ci_compiled.compiled([], ["KoeCore"]))


class MainTests(unittest.TestCase):
    def run_main(self, lines, *targets, log=True):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "build.log")
            if log:
                with open(path, "w") as file:
                    file.writelines(lines)
            output = os.path.join(folder, "output")
            os.environ["GITHUB_OUTPUT"] = output
            try:
                printed = io.StringIO()
                with redirect_stdout(printed):
                    code = ci_compiled.main(["ci_compiled.py", path, *targets])
            finally:
                del os.environ["GITHUB_OUTPUT"]
            with open(output) as file:
                return code, printed.getvalue(), file.read()

    def test_writes_true_to_the_step_output(self):
        self.assertEqual(self.run_main(RECOMPILED_CORE, "KoeCore", "KoeCoreTests"),
                         (0, "compiled=true\n", "compiled=true\n"))

    def test_writes_false_to_the_step_output(self):
        self.assertEqual(self.run_main(NOTHING, "Koe", "KoeCore"), (0, "compiled=false\n", "compiled=false\n"))

    def test_a_missing_log_counts_as_compiled(self):
        self.assertEqual(self.run_main([], "KoeCore", log=False), (0, "compiled=true\n", "compiled=true\n"))

    def test_without_targets_it_refuses(self):
        with redirect_stdout(io.StringIO()):
            self.assertEqual(ci_compiled.main(["ci_compiled.py", "build.log"]), 2)


if __name__ == "__main__":
    unittest.main()
