.PHONY: verify sim capture verilog
verify: verilog
	python3 scripts/verify.py
	python3 scripts/compare.py
	python3 scripts/verilog.py --netlist
	python3 scripts/faults.py
	python3 scripts/check.py

verilog:
	python3 scripts/verilog.py

sim:
	python3 scripts/verify.py --sim

capture: verify
	python3 scripts/capture.py
	python3 scripts/capture.py --i2c
	python3 scripts/capture.py --read
