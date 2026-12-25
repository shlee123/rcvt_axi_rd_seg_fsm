# rcvt_axi_rd_seg_fsm

## Current stage: Functional RTL v1

- Specification: doc/specification.md
- Architecture: doc/architecture_draft.md
- Verification report: doc/verification_report.md
- Functional coverage snapshot: doc/functional_coverage.md / doc/functional_coverage.csv

Single active AR; passive Scheduler Cache/RSP data ingest, BL4/BL8,
INCR/WRAP, narrow and unaligned, collection/segment, atomic AR/tag retirement.
Parameter defaults: DRAM_DATA_WIDTH=1024, DRAM_BURST_WIDTH=4096,
RSP_FIFO_WIDTH=2048, AR_FIFO_WIDTH=51.

### Run inside WSL

- `make check` : lint + four interface/field cases + five functional configurations + coverage gate
- `make sim` : self-checking functional simulation + coverage gate
- `make coverage` : rerun regression, produce coverage CSV/Markdown and fail on missing target bins
- `make sim SIM_ARGS=+WAVE` : functional simulation and default-case VCD
- `make wave` : regenerate VCD and open GTKWave
- `make io_check` : interface/field layout only
- `make lint` : Verilator lint
- `make synth`, `make gate_sim` : not configured for this functional version yet

Functional result (2026-12-26): 1682 completed AR, 13588 accepted AXI R beats,
24878 scheduler requests, plus five async reset/recovery tests, all PASS.
Targeted functional cross 1422/1422, LAST stall 30/30, length/boundary 80/80, BL8 unused-half 30/30.
See build/functional_coverage.csv and build/functional_coverage.md for live results.
Verification does not establish ASIC timing, code coverage closure or integration correctness.
Original starter counter files remain under doc/starter_counter and are excluded.