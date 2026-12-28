"""Rebuild the design and compare independent simulation runs."""
from pathlib import Path
import subprocess
import sys
import shutil

TOP = "serial_bus_ext"
build = Path("build")
build.mkdir(exist_ok=True)
sources = sorted(Path("rtl").rglob("*.v"))
bench = Path("tb/bench.sv")


def run(*args, log=None):
    result = subprocess.run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=120 if args[0] in ("vvp", build / "obj/Vbench") else None)
    if log:
        (build / log).write_text(result.stdout)
    if result.returncode:
        sys.exit(result.stdout)
    return result.stdout


def simulate(files, label):
    run("iverilog", "-g2012", "-Wall", "-s", "bench",
        "-o", build / label, *files, bench, log=label + "-compile.log")
    return run("vvp", "-N", build / label, log=label + ".log")


def passing(text):
    lines = [line for line in text.splitlines() if line.startswith("PASS ")]
    if len(lines) != 1:
        sys.exit(text)
    return lines[0]


def coverage(text):
    rows = [line for line in text.splitlines() if line.startswith("COVER ")]
    if not rows:
        sys.exit("No functional coverage reported")
    return rows


fast = "--sim" in sys.argv
tools = ["iverilog", "vvp"]
if not fast:
    tools.extend(["yosys", "verilator", "make", "g++"])
for tool in tools:
    if not shutil.which(tool):
        sys.exit(f"Missing dependency: {tool}")

rtl = simulate(sources, "rtl")
expected = passing(rtl)
bins = coverage(rtl)
print(*bins, expected, sep="\n", flush=True)
if fast:
    sys.exit(0)

versions = [run(tool, flag).splitlines()[0] for tool, flag in
            [("iverilog", "-V"), ("verilator", "--version"), ("yosys", "-V")]]
run("verilator", "--binary", "--timing", "--assert",
    "--top-module", "bench", "--Mdir", build / "obj", "-j", "2",
    *sources, bench, log="compile.log")
second = run(build / "obj/Vbench", log="verilator.log")
if passing(second) != expected or coverage(second) != bins:
    sys.exit("Verilator summary differs from Icarus")

# Synthesize the exact default configuration that the bench instantiates.
run("verilator", "--lint-only", "--language", "1364-2005", "--top-module", TOP, *sources, log="lint.log")
net = build / "mapped.v"
report = run("yosys", "-Q", "-T", "-p",
             f"read_verilog {' '.join(map(str, sources))}; synth -flatten -top {TOP}; "
             f"check -assert; stat; write_verilog -noattr {net}", log="synthesis.log")
# Generic Yosys netlists contain no delays. Match the testbench timescale.
net.write_text("`timescale 1ns/1ps\n" + net.read_text())
stats = report.rsplit("=== ", 1)[-1].split("\n\n", 2)
reports = [f"{TOP} (flattened)\n" + stats[1].strip()]
netlists = [net]

# Keep the RTL trace. The second Icarus invocation writes to the same dumpfile.
trace = build / "trace.vcd"
trace.replace(build / "rtl.vcd")
try:
    mapped = simulate(netlists, "netlist")
    if passing(mapped) != expected or coverage(mapped) != bins:
        sys.exit("Synthesized output differs from RTL summary")
    trace.replace(build / "netlist.vcd")
finally:
    (build / "rtl.vcd").replace(trace)

summary = "\n".join(versions + ["", "Icarus RTL", expected, "Verilator RTL", passing(second),
                                "Icarus after Yosys synthesis", passing(mapped),
                                "", "Verilator lint and Yosys check -assert passed."])
(build / "summary.txt").write_text(summary + "\n")
(build / "synthesis.txt").write_text(versions[2] + "\n\n" + "\n\n".join(reports) + "\n")
(build / "coverage.txt").write_text("\n".join(bins + [expected]) + "\n")
print(summary)
