# SPI and I²C controllers

[![Verilog RTL](assets/verilog.svg)](rtl/design.v) [![RTL and gate-level regression](https://github.com/CircuitSage25/SPI-I2C-Protocol-Controllers/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/CircuitSage25/SPI-I2C-Protocol-Controllers/actions/workflows/verify.yml)

Exchange bytes in both directions over SPI and write a register-sized payload over an open-drain I²C bus. The testbench observes the pins independently of both SPI endpoints and acts as the I²C target.

[**Verilog RTL**](rtl/design.v) · [SystemVerilog bench](tb/bench.sv) · [Verification results](results/summary.txt) · [Synthesis report](results/synthesis.txt)

## Simulation result

A5 and C3 travel in opposite directions. Both endpoints sample on rising edges, MSB first.

![SPI mode 0  /  byte exchange in Icarus Verilog](results/simulation.png)

![I²C clock stretch and address ACK](results/i2c.png)

In the second trace, the controller releases SCL at 169155 ns. The target holds the line low until 169189 ns. On the ninth clock, the writer releases SDA and the target acknowledges address `0x50`.

Each screenshot shows a window of the RTL trace with hexadecimal buses. The console reports the complete run.

## Architecture

```mermaid
flowchart LR
M[SPI master] -->|SCLK, CS, MOSI| S[SPI slave]
  S -->|MISO| M
  A[Address and payload] --> W[I2C writer]
  W -->|Pull low| P[Open drain pads]
  P -->|Resolved SDA and SCL| W
```

The top `serial_bus` joins an SPI master and slave for local exchange and exposes I²C drive enables and sense inputs. The three modules are reusable individually. All accept active-high synchronous reset. Strobe a start for one clock only when the corresponding bus is idle.

| Bus | Timing and interface |
|---|---|
| SPI | Mode 0, idle low. Load both bytes before start. The master divides the system clock by eight. Eight rising edges sample bits 7 through 0. Falling edges advance the transmit data. |
| SPI completion | Each side pulses done when its byte is ready. The slave samples SCLK using the common system clock. Gate MISO with chip select at a shared physical pad. |
| I²C | Keep both lines high before requesting a transfer. START precedes seven address bits and a zero write bit. A low ninth bit acknowledges each byte. A NACK terminates the transaction with STOP. |
| Clock stretching | The controller waits for sensed SCL high before sampling, including before STOP. The nominal bit period is four system clocks. |

The drive enables `scl_low` and `sda_low` mean pull the corresponding pin low. A zero releases it. The bench resolves a line as high only when neither participant drives low.

## Verification

Every byte value crosses SPI in each direction. The monitor checks select timing, SCLK phase, pin order and completion. I²C tests cover 16 successful writes, 16 address NACKs and 16 data NACKs. On alternate transfers the target holds a clock low across four controller samples. The monitor reconstructs the address and payload from SDA, checks ACK turnaround and counts clocks up to STOP.

```text
COVER 256 SPI byte values per direction | 16 address NACKs | 16 data NACKs
PASS 256 SPI exchanges | 48 I2C writes attempted | 24 stretched clocks
```

The same assertions passed in [Icarus RTL](results/rtl.log), [Verilator RTL](results/verilator.log) and [Icarus after Yosys synthesis](results/netlist.log). The regression compares the coverage and pass lines across runs. The [fault log](results/faults.txt) records three intentionally broken copies that compiled and then failed assertions. These checks measure specific scenarios and faults.

## Reproduce the tests

From a clean checkout on Ubuntu 24.04 or Debian 13, run

```sh
sudo apt-get update
sudo apt-get install -y python3 make iverilog verilator g++ yosys gtkwave
make sim                 # Icarus only
make verify              # two simulators, synthesis, netlist replay, faults and links
gtkwave build/trace.vcd  # optional interactive inspection
```

The [build scripts](scripts/) keep temporary files in `build/`. Compare `trace.vcd` with `netlist.vcd` using the bench signals. To refresh [results](results/), install Playwright in a Python virtual environment, run `python -m playwright install chromium` and then `make capture`. The [CI workflow](.github/workflows/verify.yml) checks the recorded coverage and retains logs and VCD files for seven days.

GitHub language statistics count the Verilog implementation. SystemVerilog tests and Python automation are tracked separately.

## Limits and next experiment

SPI uses a common system clock and mode 0 only. I²C implements single-controller writes without timeout, arbitration, reads or repeated START. Add a repeated-START read, input filtering and pad timing constraints before a board trial. Yosys reports generic cells. The tests establish no board measurements, timing closure or physical area.

## Interview questions

Why release SDA before the ninth clock? How can SPI loopback pass with the wrong bit order on both endpoints?

## References and license

[NXP I²C bus specification](https://www.nxp.com/docs/en/user-guide/UM10204.pdf) · [Yosys](https://yosyshq.readthedocs.io/projects/yosys/en/latest/) · [MIT](LICENSE) · [Engineering portfolio](https://github.com/CircuitSage25/ECE-Engineering-Portfolio)
