# SPI mode 0 and I²C register transactions

[![Verilog RTL](assets/verilog.svg)](rtl/design.v) [![RTL and gate-level regression](https://github.com/CircuitSage25/SPI-I2C-Protocol-Controllers/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/CircuitSage25/SPI-I2C-Protocol-Controllers/actions/workflows/verify.yml)

The SPI master and slave exchange a byte in both directions. The I²C controller writes bytes and reads registers using repeated START. An independent bus monitor checks what actually travels on the pins, including during simultaneous transfers.

[**RTL · serial_bus_ext**](rtl/design.v) · [Verilog test](tb/check_v.v) · [SystemVerilog bench](tb/bench.sv) · [Verification results](https://github.com/CircuitSage25/ECE-Engineering-Portfolio/blob/main/RTL_PROTOCOL_RESULTS.md#project-8)

## Run a Verilog-only test

With Icarus Verilog, Python 3 and Make installed, run `make verilog` from the repository root. The [runner](scripts/verilog.py) compiles the design and the standalone bench using `iverilog -g2005`. No SystemVerilog sources are needed.

Both controllers start on the same clock. The monitor reconstructs `A4 B5` on I²C while the SPI endpoints exchange `96` and `3C`. The target holds SCL low for 12 samples just before STOP. The writer must keep SDA low and wait before reporting completion.

```text
PASS concurrent SPI and I2C | 12 samples with SCL held low before STOP
```

[View the RTL and synthesized netlist result](results/verilog.txt)

## Simulation Results (Required)

Each annotated reference pairs a bus transaction with the original simulation output.

### SPI mode 0 – byte exchange

In SPI mode 0, each endpoint must sample the other byte on rising SCLK edges, starting with the most significant bit.

![Annotated reference for SPI mode 0 – byte exchange](results/simulation.png)

### I²C clock stretching

The controller must wait while the target holds SCL low, then sample the address acknowledgment on the ninth clock.

![Annotated reference for I²C clock stretching](results/i2c.png)

### I²C register readback

The read must issue a repeated START and return `A5` from register `FF` without a timeout.

![Annotated reference for I²C register readback](results/read.png)

## Simulation Results (Observed)

Native GTKWave 3.3.121 captures from the Icarus Verilog simulation. Marker times are in nanoseconds and bus values are hexadecimal.

### SPI mode 0 – byte exchange in GTKWave

**680 ns** · The master received `C3` and the slave received `A5`. The master signals completion with `master_done=1`.

![GTKWave capture of SPI mode 0 – byte exchange](results/gtkwave.png)

### I²C clock stretching in GTKWave

**169170 ns** · `scl_low=0` shows that the controller released SCL. The target still holds `scl_i=0` with `stretch=1` until 169189 ns.

![GTKWave capture of I²C clock stretching](results/gtkwave-i2c.png)

### I²C register readback in GTKWave

**500870 ns** · Following the repeated START at 500095 ns, `read_data=A5` and `done=1` with `nack=0` and `timeout=0`.

![GTKWave capture of I²C register readback](results/gtkwave-read.png)

<details>
<summary>Reopen these waveforms in GTKWave</summary>

After installing the project dependencies and GTKWave, run `make verify` from the repository root. Choose one of the three views in the order shown above.

```sh
gtkwave -6 -r results/gtkwave.rc build/trace.vcd results/gtkwave.gtkw
gtkwave -6 -r results/gtkwave.rc build/trace.vcd results/gtkwave-i2c.gtkw
gtkwave -6 -r results/gtkwave.rc build/trace.vcd results/gtkwave-read.gtkw
```

</details>

## Architecture and interface

```mermaid
flowchart LR
  M[SPI master] -->|CS, SCLK, MOSI| S[SPI slave]
  S -->|MISO| M
  H[Host command] --> C[I2C controller]
  C -->|Pull low| P[Open drain pads]
  P -->|Resolved SCL and SDA| C
  C -->|Data and status| H
```

### SPI

The `serial_bus_ext` verification top joins `spi_master` and `spi_slave` on one system clock. For an external target, instantiate `spi_master` separately and connect MISO to the input pin. Drive both transmit bytes before start in the local example. Pulse start for one cycle while CS is high. The master produces SCLK at one eighth of the system frequency. Both endpoints sample on rising edges and advance on falling edges. Read each receive byte when its done pulse is high.

The slave uses a faster shared clock to detect SCLK edges. Gate its MISO output with chip select at the pad if multiple slaves share a line.

### I²C

Instantiate `i2c_controller` for an external bus. The address is seven bits. Pulse `start` for one clock when both lines are high and `busy` is low. Inputs latch at acceptance. In the verification top, `i2c_start` and `payload` connect to `start` and `data`.

| `use_reg` | `read_reg` | Wire transaction |
|---|---|---|
| 0 | 0 | START → address + W → data → STOP |
| 1 | 0 | START → address + W → register → data → STOP |
| Either | 1 | START → address + W → register → repeated START → address + R → byte → controller NACK → STOP |

Every transmitted byte requires a target ACK. When `done` pulses, check `timeout` and `nack` before using `read_data`. A final controller NACK ends a successful read. A target NACK terminates the request with STOP. If SCL stays low for `STRETCH_LIMIT` consecutive wait clocks (default 255), the controller releases both lines and reports a timeout. Retry only after the bus is idle.

Both pads need pull-ups. Place the following assignments at the bidirectional I/O boundary.

```verilog
assign scl_pad = scl_low ? 1'b0 : 1'bz;
assign sda_pad = sda_low ? 1'b0 : 1'bz;
assign scl_i = scl_pad;
assign sda_i = sda_pad;
```

The nominal SCL period is four controller clocks. A 400 kHz input clock gives a nominal 100 kHz SCL before stretching. Use a suitable peripheral clock and verify pad and input timing for the target. The earlier `serial_bus` and `i2c_writer` modules retain their single-byte interfaces.

## Full regression

A pin-level monitor checks 256 SPI exchanges and 48 single-byte I²C attempts. The target acknowledges 16 transfers, rejects 16 addresses and rejects 16 data bytes. It stretches 24 clocks. A separate 256-byte register model stores each byte reconstructed from SDA. The driver reads all locations in reverse order using repeated START and checks for a final controller NACK. Further trials reject the read address, hold SCL low through timeout and verify that another command completes without reset.

```text
COVER 256 SPI values each way | address, data and read address NACK | SCL timeout
PASS 256 SPI exchanges | 48 raw attempts | 256 register writes | 256 repeated-START reads
```

| Check | Recorded evidence |
|---|---|
| Verilog-2005 bench | [Icarus RTL and netlist](results/verilog.txt) |
| SystemVerilog bench | [Icarus RTL](results/rtl.log) · [Verilator RTL](results/verilator.log) · [Icarus netlist](results/netlist.log) |
| Synthesis | [Yosys cell breakdown](results/synthesis.txt) · [Tool versions](results/summary.txt) |
| Fault injection | [Three detected faults](results/faults.txt) · [Mutation script](scripts/faults.py) |

Each faulty copy must compile and trigger a testbench failure. The [CI workflow](.github/workflows/verify.yml) also compares fresh results with the committed Verilog and coverage reports.

<details>
<summary><strong>Install the tools and reproduce the evidence</strong></summary>

On Ubuntu 24.04 or Debian 13, run the following from the repository root.

```sh
sudo apt-get update
sudo apt-get install -y python3 make iverilog verilator g++ yosys gtkwave
make verilog             # standalone Verilog-2005 test
make sim                 # SystemVerilog bench and RTL trace
make verify              # both benches, lint, synthesis, replay, faults and links
gtkwave -6 -r results/gtkwave.rc build/trace.vcd results/gtkwave.gtkw
```

The [scripts](scripts/) keep generated files in `build/`. Compare `trace.vcd` and `netlist.vcd` using the bench signals. To refresh the annotated reference, install Playwright in a virtual environment, run `python -m playwright install chromium` and then `make capture`. GitHub Actions keeps logs and VCDs for one week.

</details>

## Design review

**How can loopback pass when bit order is wrong?**

Two endpoints using the same reversed convention can agree on the byte. The bench also checks the expected MSB on each rising clock edge, so a shared mistake is visible.

## Limits and next experiment

SPI covers mode 0 with a shared system clock. I²C supports a single controller, one-byte register addresses and one-byte payloads. Multi-controller arbitration, bursts and bus-clear pulses remain outside the design. Before using real pins, add board-specific synchronization and verify rise times. Generic synthesis does not measure timing, physical area or board behavior.

## RTL and netlist comparison

`make verify` [compares the traces](scripts/compare.py) of all 15 monitored outputs from the first reset edge at 5 ns. It checks settled values and transition times, including X and Z bits, and reports the first difference. See `build/comparison.txt` for the interval checked. This covers the simulated inputs with zero gate delays.

## References and license

[NXP I²C bus specification](https://www.nxp.com/docs/en/user-guide/UM10204.pdf) · [Yosys](https://yosyshq.readthedocs.io/projects/yosys/en/latest/) · [MIT](LICENSE) · [Engineering portfolio](https://github.com/CircuitSage25/ECE-Engineering-Portfolio)
