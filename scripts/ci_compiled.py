"""Tells whether a SwiftPM build compiled any of the named targets, so the Budget step can hold a run that rebuilt
its own sources to the cold budget. A tree restored from an older commit recompiles nearly as much as no tree at all
when those sources changed. SwiftPM's plugin lines (`Compiling plugin GenerateManual`) come in every run and never
count, and neither do packages: only the named targets do.

Usage: ci_compiled.py <log> <target>... prints `compiled=true` or `compiled=false` and appends it to $GITHUB_OUTPUT."""

import os
import re
import sys

COMPILING = re.compile(r"\[\d+/\d+\] Compiling (\S+) ")


def compiled(lines, targets):
    """Whether any line is SwiftPM compiling a file of one of the targets."""
    wanted = set(targets)
    for line in lines:
        match = COMPILING.search(line)
        if match and match.group(1) in wanted:
            return True
    return False


def decide(path, targets):
    """Reads the log at path. A missing log means the build never wrote one, so what compiled is unknown and the
    run counts as compiled: the cold budget, never a strict one it cannot be held to."""
    try:
        with open(path, errors="replace") as log:
            return compiled(log, targets)
    except FileNotFoundError:
        return True


def main(argv):
    if len(argv) < 3:
        print("usage: ci_compiled.py <log> <target>...", file=sys.stderr)
        return 2
    line = f"compiled={'true' if decide(argv[1], argv[2:]) else 'false'}"
    print(line)
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a") as file:
            file.write(line + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
