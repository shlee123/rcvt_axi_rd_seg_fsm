# Functional Coverage Matrix

**PASS**; input: functional_check.log.

Coverage samples are emitted after all data/handshake/retire checks pass. Actual source comes from completed RSP/Cache ACK counts; stall bins use the longest observed consecutive RVALID && !RREADY interval.

| AXI bits | DRAM BL4 bits | Baseline hit | Required | Targeted hit | Completed AR | R beats | DRAM blocks | RSP ACK | Cache ACK |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1024 | 4096 | 22 | 414 | 414 | 466 | 3192 | 1375 | 689 | 686 |
| 128 | 128 | 23 | 252 | 252 | 304 | 2603 | 1228 | 594 | 634 |
| 256 | 128 | 24 | 306 | 306 | 358 | 2756 | 1740 | 833 | 907 |
| 1024 | 32 | 23 | 414 | 414 | 466 | 3287 | 20318 | 8919 | 11399 |
| 8 | 4096 | 15 | 36 | 36 | 88 | 1750 | 217 | 113 | 104 |
| **Total** | | **107** | **1422** | **1422** | **1682** | **13588** | **24878** | **11148** | **13730** |

- Baseline (original directed/random tests): 107/1422 (7.52%).
- Targeted cross: 1422/1422 (100.00%).
- LAST stall >=3 cycles: 30/30 (BL x actual source x config).
- Length / 4 KiB end boundary: 80/80 (BL x config x kind x length).
- BL8 unused-half drain, delayed second block by 20 cycles: 30/30 (lower/upper x actual source x config).
- Async reset while output stalled: 5/5 configs.
- Delayed RSP ACK: 5/5 configs, 273 observed requests (completed AR only).

## Scope and exclusions

- Primary cross: configuration x BL4/BL8 x INCR/WRAP x every legal ARSIZE x size alignment x actual data source x observed R_FIFO stall duration.
- Unaligned WRAP and unaligned one-byte transfers are excluded as illegal/impossible. FIXED/invalid AR are outside the agreed upstream contract. WRAP tests use nonzero start offset.
- Targeted short/long stalls force 2/35 cycles; actual bins are zero, 1-11, >=12. The dedicated LAST tests force three cycles and verify held payload.
- Additional length bins: WRAP 2/4/8/16; INCR 1/2/255/256 one-byte beats ending at a 4 KiB boundary.
- Each case keeps burst_mode fixed while out of reset, reinitializing between modes.
- This is plan-specific functional coverage, not line/branch/toggle/FSM coverage, proof of all legal address patterns/parameters, formal verification, parent integration or STA. High 32-bit address region, all timing interleavings and all possible cross dimensions remain unclosed.

Detailed per-bin hit counts: functional_coverage.csv.
