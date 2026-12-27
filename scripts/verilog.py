"""Compile and execute a standalone IEEE 1364-2005 test, with no SV sources."""
from pathlib import Path
import subprocess
import sys

build = Path("build")
build.mkdir(exist_ok=True)
mapped = "--netlist" in sys.argv
label = "netlist" if mapped else "rtl"
design = "rtl/design.v"
if mapped:
    design = "build/mapped.v"

output = build / ("v2005-" + label)
defines = ["-DMAPPED"] if mapped else []
subprocess.run(["iverilog", "-g2005", "-Wall", "-s", "check_v", *defines,
                "-o", output, design, "tb/check_v.v"], check=True)
# -N makes $stop fail non-interactively. Also reject an early $finish.
sim = subprocess.run(["vvp", "-N", output], text=True, stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT, timeout=60)
(build / f"v2005-{label}.log").write_text(sim.stdout)
lines = [s for s in sim.stdout.splitlines() if s.startswith("PASS ")]
if sim.returncode or len(lines) != 1:
    sys.exit("Verilog-2005 check failed\n" + sim.stdout)
result = lines[0] + "\n"
if mapped:
    if (build / "v2005-rtl.txt").read_text() != result:
        sys.exit("Verilog-2005 RTL and netlist results differ")
    (build / "verilog.txt").write_text("IEEE 1364-2005 | Icarus RTL and Yosys netlist\n" + result)
else:
    (build / "v2005-rtl.txt").write_text(result)
print(label, result.strip())
