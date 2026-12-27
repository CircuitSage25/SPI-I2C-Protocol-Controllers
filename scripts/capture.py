"""Render bench-level signals from the Icarus VCD, then capture the report in Chromium."""
from pathlib import Path
from html import escape
import shutil
import sys
from playwright.sync_api import sync_playwright

TITLE, NOTE, START, STEP, INPUTS, OUTPUTS = ('SPI mode 0  /  byte exchange', 'A5 and C3 travel in opposite directions. Both endpoints sample on rising edges, MSB first.', 0, 60, 'spi_start master_tx slave_tx', 'cs_n sclk mosi miso master_rx slave_rx master_done slave_done')
filename = "simulation.png"
if "--i2c" in sys.argv:
    filename = "i2c.png"
    TITLE = "I²C  /  clock stretching and address ACK"
    NOTE = "At 169155 ns the controller releases SCL. The target keeps it low until 169189 ns, then acknowledges the address."
    START, STEP = 168980, 40
    INPUTS, OUTPUTS = "i2c_start address stretch ack scl_i sda_i", "busy scl_low sda_low nack"
if "--read" in sys.argv:
    filename = "read.png"
    TITLE = "I²C  /  register readback"
    NOTE = "SDA falls while SCL is high at 500095 ns. After this repeated START, the target returns A5 from register FF."
    START, STEP = 499960, 80
    INPUTS, OUTPUTS = "address reg_addr read_reg scl_i sda_i", "sda_low read_data busy done nack timeout"
names = INPUTS.split() + OUTPUTS.split()
build = Path("build")
results = Path("results")
results.mkdir(exist_ok=True)
vcd = (build / "trace.vcd").read_text()
assert "$timescale\n\t1ps" in vcd, "Expected Icarus 1 ps trace"
signals = {}
events = {key: [] for key in names}
depth = t = 0
for line in vcd.splitlines():
    if line.startswith("$scope "):
        depth += 1
    elif line.startswith("$upscope"):
        depth -= 1
    elif depth == 1 and line.startswith("$var "):
        _, _, size, code, key, *_ = line.split()
        if key in events:
            signals[code] = key, int(size)
    elif line.startswith("#"):
        t = int(line[1:]) / 1000
    elif line and line[0] in "01xz b" and line[0] != " ":
        val, code = line[1:].split() if line[0]=="b" else (line[0],line[1:])
        if code in signals:
            key, width = signals[code]
            if events[key] and events[key][-1][1] == val:
                continue
            events[key].append((t, val, width))

end = START + 12 * STEP
assert t >= end
svg = []
height = len(names)*44+56


def x(time):
    return 180 + (time - START) * 84 / STEP


def label(px, y, text, color="#b9cde6", align="start"):
    svg.append(f'<text x="{px}" y="{y}" fill="{color}" text-anchor="{align}">{escape(text)}</text>')


label(18, 26, "TIME / ns")
for i in range(13):
    px = x(START+i*STEP)
    label(px,26,str(START+i*STEP),align="middle")
    svg.append(f'<path d="M{px} 38V{height-6}" stroke="#243954" stroke-dasharray="4 4"/>')
for j, name in enumerate(names):
    y = 63 + j*44
    color = "#7faeff" if name in INPUTS.split() else "#43e6d0"
    label(18, y+5, name, color)
    assert events[name], name
    values = events[name]
    first = True
    for (a,val,w),(b,*_) in zip(values,values[1:]+[(end,None,None)]):
        if a>=end or b<=START or b<=a:
            continue
        u,v = x(max(a,START)),x(min(b,end))
        if "x" in val or "z" in val:
            label((u+v)/2,y+5,"X","#ffbb77","middle")
        elif w==1:
            level = y-11 if val=="1" else y+11
            path = f"M{u} {level}H{v}"
            if not first:
                path += f"M{u} {y-11}v22"
            svg.append(f'<path d="{path}" stroke="{color}" stroke-width="2.5" fill="none"/>')
        else:
            svg.append(f'<path d="M{u} {y}l5 -13H{v-5}l5 13 -5 13H{u+5}Z" fill="{color}" fill-opacity=".09" stroke="{color}" stroke-width="1.6"/>')
            if v-u > 9*((w+3)//4)+5:
                label((u+v)/2,y+5,f"{int(val,2):0{(w+3)//4}X}",color,"middle")
        first = False

    assert not first, name
log = (build / "rtl.log").read_text()
summary = (build / "summary.txt").read_text()
passed = next(s for s in log.splitlines() if s.startswith("PASS "))
assert summary.count(passed)==3
compat = (build / "verilog.txt").read_text().splitlines()[-1]
assert compat.startswith("PASS ")
html = f"""<!doctype html><meta charset="utf-8"><style>
body{{width:1220px;margin:0;background:#081529;color:#f1f6ff;padding:36px 42px;font:18px 'DejaVu Sans'}}
header,footer{{display:flex;justify-content:space-between;align-items:center}}
header{{letter-spacing:2px;color:#85b5ff;font:bold 16px monospace}}
b{{color:#43e6d0}}h1{{margin:20px 0 8px;font-size:34px}}p{{margin:0 0 24px;color:#bfd2ec}}
svg{{font:14px 'DejaVu Sans Mono';background:#0c1e35;border:1px solid #274261;border-radius:12px}}
pre{{padding:16px 20px;background:#102942;font:16px/1.55 'DejaVu Sans Mono';border-left:4px solid #43e6d0}}
footer{{color:#afc5e4;font:16px monospace}}span{{color:#7faeff}}
</style><header>CIRCUITSAGE25 &nbsp; / &nbsp; DIGITAL DESIGN <b>RTL + NETLIST &nbsp; PASS</b></header>
<h1>{escape(TITLE)}</h1><p>{escape(NOTE)}</p>
<svg width="1220" height="{height}">{''.join(svg)}</svg>
<pre>$ vvp build/rtl\n{escape(log.strip())}\n\n$ make verilog\n{escape(compat)}</pre>
<footer><div><span>● Input</span> &nbsp; <b>● Output</b> &nbsp; Buses in hex</div>
<div>Icarus Verilog &nbsp; / &nbsp; trace.vcd &nbsp; / &nbsp; 1 ps resolution</div></footer>"""
report = (build / (filename + ".html")).resolve()
report.write_text(html)
with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=shutil.which("chromium"))
    page = browser.new_page(viewport={"width":1304,"height":500})
    page.set_content(html)
    assert page.evaluate("document.documentElement.scrollWidth") <= 1304
    page.screenshot(path=results/filename,full_page=True)
    browser.close()
for filename in ["summary.txt","synthesis.txt","coverage.txt","verilog.txt","faults.txt","rtl.log","netlist.log","verilator.log"]:
    shutil.copyfile(build/filename, results/filename)
