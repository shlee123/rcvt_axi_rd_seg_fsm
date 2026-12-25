# rcvt_axi_seg_fsm

## Start
Run these in WSL2 Ubuntu:
- `make check`: tool versions, lint, self-checking simulation, synthesis
- `make sim`: RTL simulation, creates `build/rcvt_axi_seg_fsm.vcd`
- `make synth`: generic netlist at `build/rcvt_axi_seg_fsm_netlist.v`
- `make gate_sim`: zero-delay functional simulation of generic netlist
- `make wave`: GTKWave
- `code .`: VS Code WSL; Ctrl+Shift+B runs RTL: check

The generated RTL is an 8-bit counter example, **not** an implementation of your
intended design. Replace the module and testbench as needed. The testbench
checks reset, hold, increment, wrap-around and times out on failure. Preserve a
clear SIMULATION PASS marker on success. Put RTL sources in compilation order
in Makefile's RTL variable, especially packages.

`sim/` is for simulator settings, `syn/` for synthesis scripts/constraints,
`doc/` for specs. Outputs are ignored by Git.
Yosys synthesis is generic, not foundry-specific timing, area or power sign-off.
Commercial ASIC libraries and proprietary RTL should not be pushed to an
unauthorized repository. Git init is local; no remote is configured.
