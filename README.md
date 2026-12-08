# Power-state management and multi-clock subsystem verification

[![ci](https://github.com/hjsanjana/power-state-multiclock-verif/actions/workflows/ci.yml/badge.svg)](https://github.com/hjsanjana/power-state-multiclock-verif/actions/workflows/ci.yml)
![sim](https://img.shields.io/badge/sim-Verilator%205%20%2B%20UVM-6a4ce2)

A subsystem with three clocks and two switchable power domains, and the UVM
environment that verifies its power management. An always-on controller moves
it between power states (ON, A_GATED, A_RET, ALL_RET, OFF, plus FAULT) by
running fixed micro-sequences of quiesce, isolation, retention save/restore,
clock gating, reset and power-switch steps. Every step crosses a clock
boundary, and every acknowledgement the controller waits for comes back
across one.

```
             clk_aon: pm_ctrl (APB registers, sequencer, timeouts) + retention storage
              │ stop/iso/clk/rst/pwr/save/restore   ▲ synchronized acks (quiesced, clock, reset, power-good)
              ▼                                     │
 stream in ─► [iso] ─► domain A ─► [iso] ─► async FIFO ─► [iso] ─► domain B ─► [iso] ─► stream out
                    clk_a, ICG, retained context   (always on)   clk_b, ICG, retained counter
```

```
power down:  stop -> wait quiesced -> isolate -> [save] -> clock off -> reset -> power off
power up:    (power-good low) -> power on -> clock on -> release reset -> [restore] -> remove isolation -> run
```

## Results

| | |
|---|---|
| **Regression** | 8 tests x 6 seeds: **48/48 pass**, every seed with new random clock periods (from domain B 4x faster than A to A 2.4x faster than B), jitter and power-switch ramp times |
| **Data integrity** | **30 K words** checked end to end across **1,944 power-state transitions**; a word lost, duplicated or corrupted by any transition fails the run |
| **Assertions** | 21 SVA properties (most instantiated once per domain) on sequencing order, clocks, resets, isolation clamps and FIFO pointers: 0 failures |
| **Functional coverage** | **20/20 bins**: every legal transition, every illegal request refused in every state (200 refusals), busy requests, switch timeout into FAULT, power-on reset mid-transition, re-power while a switch is still ramping down, clock ratio classes |
| **Seeded bugs** | **16/16 caught**, each by the assertion or check meant for it; 1 more proven unobservable (see below) |
| **Bugs found in my own RTL** | 4 (stale idle, stale power-good, write into a full FIFO, isolation not safe at power-on); all now seeded bugs |

Full regression report: [`results/regression.md`](results/regression.md)
(coverage, latency per transition, SVA cover counts, every run with its clocks).

## Making power loss visible to an ordinary simulator

Verilator is not power-aware, so three small models stand in for silicon
(the details are in [`docs/DESIGN_NOTES.md`](docs/DESIGN_NOTES.md)):

* **`pm_pd_reg`**: every flop in a switchable domain loses its contents to
  random values when the supply drops, and stays random after power-up unless
  reset is held.
* **`pm_pd_out`**: every output pin of an unpowered domain carries new random
  values each cycle (what UPF simulators call corruption). Only an isolation
  cell keeps that out of the always-on logic.
* **Power switches** with random 30-400 ns ramps that finish a transition
  once started, and can be made to never answer (fault injection).

With these, a missing isolation cell, a lost retention save, or a clock
enabled before power is good shows up as corrupted data or a failed
assertion, not a silent pass. Under `SYNTHESIS` the models reduce to plain
flops and wires.

## Sequencing rules (SVA, `dv/sva/pm_sva.sv`)

| Rule | Assertion |
|---|---|
| A domain whose switch is off is isolated, held in reset and unclocked | `a_off_is_safe` |
| Isolation goes on only after the domain has stopped and drained | `a_quiesced_before_isolation` |
| Context is saved before power goes, for every retention target | `a_saved_before_power_off` |
| Save happens on a domain that is isolated, clocked and powered | `a_isolated_before_save` |
| The clock comes back only on a powered domain | `a_clock_needs_power` |
| Reset is released only with power and clock present | `a_reset_release_needs_clock` |
| Restore happens after reset release, while still isolated | `a_restore_after_reset` |
| Isolation is removed only from a live, restored domain | `a_iso_release_needs_live_domain` |
| No clock edge ever reaches an unpowered domain | `a_no_clock_without_power` |
| The gated clock never glitches | `a_gclk_rises_with_root`, `a_gclk_falls_with_root` |
| Domain resets release on a clock edge | `a_reset_release_synchronous` |
| State changes follow the legal graph, only at the end of a sequence | `a_legal_transition`, `a_state_changes_only_at_end` |
| FIFO Gray pointers change one bit at a time | `a_wgray_one_bit`, `a_rgray_one_bit` |
| No write when full, no read when empty; isolation clamps hold | `a_no_write_when_full`, `a_no_read_when_empty`, `a_iso_*_clamps` |
| A clock is gated only while its domain is stopped or isolated | `a_gated_domain_is_stopped` |
| From time zero, nothing leaves a domain during power-on reset | `a_clamped_during_por_a`, `a_clamped_during_por_b` |

## The UVM environment

* **Clocks:** `clk_aon`, `clk_a` and `clk_b` get new periods per seed, with
  per-edge jitter, so each seed is a different phase relationship.
* **Agents:** an APB master for the controller, a source driver on domain A
  that offers words with random gaps (and must never see a word "accepted"
  by a gated domain), and a sink monitor on domain B with random back-pressure.
* **Scoreboard:** a reference model of A's context mixing and B's running
  count. Every word must come out once, in order, correctly transformed. The
  model knows where state is legitimately lost (OFF without retention, FAULT
  recovery, power-on reset), and nowhere else.
* **Tests:**

| test | what it stresses |
|---|---|
| `pm_smoke_test` | every legal transition at least once, with traffic in between; every illegal request refused in every state |
| `pm_random_test` | random walk over the state graph with illegal requests mixed in |
| `pm_retention_test` | retention round trips under heavy traffic: the context must survive |
| `pm_gating_test` | clock gating while the FIFO is full and the source is pushing |
| `pm_quiesce_test` | slow domain clock, fast controller clock, half-busy source: the stale-idle race |
| `pm_fault_test` | a power switch that never answers: timeout into FAULT, only OFF accepted, cold-boot recovery |
| `pm_busy_test` | requests during a running transition are refused, the running one completes |
| `pm_por_test` | power-on reset in the middle of transitions and traffic; re-power while switches are still ramping down |

## Four bugs found in my RTL

1. **Stale idle.** The controller set STOP and waited for the domain's idle
   flag, which came back through a synchronizer, so the first reading could
   be from before STOP arrived. The domain accepted one more word and was
   isolated with it inside (`a_quiesced_before_isolation`, seed 2944). Fix:
   the domain reports *quiesced* (stop seen and idle), which cannot be stale.
2. **Stale power-good after a power-on reset.** The controller came back in
   OFF while the power switch was still ramping down. The next power-up
   trusted the old "power good", enabled the clock, and the supply then
   dropped under a running domain (`a_no_clock_without_power`). Fix:
   power-up first waits for power-good to read low.
3. **Write into a full FIFO.** Domain A held its write high while the FIFO
   was full. No data was lost, but the interface contract was broken
   (`a_no_write_when_full`, only in the gating test where the sink is slow).

4. **Isolation not safe at power-on.** A clean-clone check ran `make run`
   with its default seed 1, which the regression never uses, and the
   scoreboard saw a word at 9 ns. Until the first always-on clock edge
   applies reset, the controller's isolation outputs hold random power-up
   values, and domain B, still unpowered, drives garbage. Silicon has the same
   hazard. Fix: the isolation cells also clamp while the POR pin is low, and
   `a_clamped_during_por_a/b` check it from time zero, with no reset
   disabling them.

Bugs 1 and 2 never appeared in the directed smoke test. They needed a random
clock ratio and a reset at the wrong moment. Bug 4 needed a seed outside the
regression list. That is the case for keeping `make run` on a different seed
than `make regress`.

## Seeded bugs

`scripts/mutation_test.py` applies each bug in `bugs/mutations.json` to a copy
of the RTL, rebuilds, and runs all 8 tests on 2 seeds. "Runs failed" shows how
many of the 16 runs caught it. A low count is fine when a single directed test
targets the bug.

| bug | file | caught by | runs failed |
|---|---|---|---|
| controller trusts 'idle' before its stop request has reached the domain (the original bug) | `pm_subsystem.sv` | SVA `a_quiesced_before_isolation` | 2/16 |
| power-up accepts a stale power-good from a switch still ramping down (the original bug) | `pm_ctrl.sv` | SVA `a_no_clock_without_power` | 2/16 |
| domain A drives the FIFO write while it is full (the original bug) | `pm_domains.sv` | SVA `a_no_write_when_full` | 8/16 |
| isolation depends only on the controller, whose outputs are random until its reset arrives (the bug found by a clean-clone run) | `pm_subsystem.sv` | SVA `a_clamped_during_por_a` | 7/16 |
| power-up removes isolation before releasing reset and restoring | `pm_ctrl.sv` | SVA `a_iso_release_needs_live_domain` | 16/16 |
| power-up enables the clock before the supply is good | `pm_ctrl.sv` | SVA `a_no_clock_without_power` | 16/16 |
| power-down cuts the supply before isolating | `pm_ctrl.sv` | SVA `a_saved_before_power_off` | 14/16 |
| retention storage never captures the context | `pm_subsystem.sv` | scoreboard (wrong output after a power cycle) | 11/16 |
| domain A ignores the restore pulse | `pm_subsystem.sv` | scoreboard (wrong output after a power cycle) | 11/16 |
| isolation cell missing on domain A's FIFO write | `pm_subsystem.sv` | SVA `a_clamped_during_por_a` | 16/16 |
| FIFO write pointer crosses clock domains in binary | `pm_async_fifo.sv` | SVA `a_wgray_one_bit` | 16/16 |
| domain reset released asynchronously (no synchronizer) | `pm_subsystem.sv` | SVA `a_reset_release_synchronous` | 14/16 |
| clock gate without the enable latch (glitches) | `pm_cells.sv` | SVA `a_gclk_falls_with_root` | 16/16 |
| domain A offers READY while its clock is gated | `pm_domains.sv` | *equivalent: cannot be observed (see below)* | 0/16 |
| controller accepts A_GATED -> ALL_RET | `pm_ctrl.sv` | SVA `a_legal_transition` | 2/16 |
| acknowledgement timeout never fires | `pm_ctrl.sv` | test check: transition to A_RET never finished | 2/16 |
| a second request during a transition restarts the sequencer | `pm_ctrl.sv` | test check: second request not refused: 00002008 | 2/16 |

The campaign also tested the testbench. Three mutants first got through:

* The missing isolation cell survived every run, and trusting a stale
  power-good was caught in only 1 run of 16. Both exposed models that were
  kinder than silicon. The fixes (`pm_pd_out`, a switch model that finishes
  its transitions, and a directed re-power step in `pm_por_test`) are
  described in the design notes.
* Accepting A_GATED -> ALL_RET survived because illegal requests were drawn at
  random. The smoke test now requests every illegal target from every state.

**One mutant is equivalent.** Removing `clk_on` from domain A's READY
(`ready-ignores-gate`) cannot change behaviour at system level. The controller
gates a clock only after the domain is stopped and drained, and releases stop
only after the clock is back, so READY is already low whenever the gate is
closed. Instead of dropping the mutant, that argument is now an assertion
(`a_gated_domain_is_stopped`) that holds in every run. The `clk_on` term stays
in the RTL as a safeguard for reuse with a different controller.

## Running it

```bash
make sim                                  # Verilator 5 + UVM (fetched by scripts/fetch_uvm.sh)
make run TEST=pm_retention_test SEED=3    # one test; +pm_trace / +pwr_trace print the sequencing
make regress SEEDS=6                      # 8 tests x seeds -> results/regression.md
make bugs                                 # seeded-bug campaign -> results/mutations.json
make lint                                 # RTL lint, synthesis view
```

## Scope

Simulation only. Power intent is written in RTL (isolation, retention and
switch cells as modules) rather than UPF, and power loss is modelled as
described above, not by a power-aware simulator. Synchronizers are ideal
two-flop delays here (metastability injection is in
[cdc-async-fifo-verif](https://github.com/hjsanjana/cdc-async-fifo-verif)).
Analog ramp shapes and in-rush current are not modelled.

## License

MIT
