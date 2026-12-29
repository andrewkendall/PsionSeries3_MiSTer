#!/usr/bin/env python3
"""check_timing.py PROJECT.sta.rpt: exit 0 only if Quartus's report is complete
and every slack in all four corners is positive or zero. Anything missing or
unreadable counts as a failure."""
import math
import re
import sys

CORNERS = ["Slow 1100mV 100C", "Slow 1100mV 0C", "Fast 1100mV 100C", "Fast 1100mV 0C"]
KINDS = ["setup", "hold", "recovery", "removal", "minimum pulse width"]


def main():
    text = open(sys.argv[1], errors="replace").read()
    slack, corner, problems = {}, None, []
    for line in text.splitlines():
        if m := re.search(r"Info: Analyzing (.+?) Model", line):
            corner = m[1]
        elif m := re.search(r"Worst-case ([a-z ]+?) slack is (\S+)", line):
            if (corner, m[1]) in slack:
                problems.append("%s: %s appears twice" % (corner, m[1]))
            slack[corner, m[1]] = min(float(m[2]), slack.get((corner, m[1]), math.inf))
    problems += ["%s: %s is missing" % (c, k) for c in CORNERS for k in KINDS if (c, k) not in slack]
    problems += ["%s: %s slack %.3f" % (c, k, v) for (c, k), v in slack.items() if not 0 <= v < math.inf]
    problems += ["unexpected corner %s" % c for c in sorted({str(c) for c, _ in slack} - set(CORNERS))]
    if "Timing requirements not met" in text:
        problems.append("Quartus: Timing requirements not met")
    if len(re.findall(r"Info: Quartus Prime (?:TimeQuest )?Timing Analyzer was successful\. 0 errors", text)) != 1 \
            or text.count("Timing Analyzer report for") != 1 \
            or text.count("Info: Running Quartus Prime TimeQuest Timing Analyzer") != 1:
        problems.append("not one finished analysis")
    for k in KINDS:
        print("%-20s %s" % (k, "  ".join("%7.3f" % slack.get((c, k), float("nan")) for c in CORNERS)))
    print("\n".join(problems) or "timing met in all corners")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
