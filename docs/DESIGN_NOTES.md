# Design notes

## What is being verified

A subsystem with three clocks and two switchable power domains. The always-on
controller moves it between five power states (ON, A_GATED, A_RET, ALL_RET,
OFF, plus FAULT) by running fixed micro-sequences. Every step that affects a
domain crosses a clock boundary, and every step the controller waits on comes
back across one.

```
power down:  stop -> wait quiesced -> isolate -> [save] -> clock off -> reset -> power off
power up:    (power-good low) -> power on -> clock on -> release reset -> [restore] -> remove isolation -> run
```

The order is the point. Each arrow is an assertion in `dv/sva/pm_sva.sv`:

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
| Nothing leaves a domain during power-on reset, from time zero | `a_clamped_during_por_a`, `a_clamped_during_por_b` |

## Making power loss visible in an ordinary simulator

Verilator is not power-aware: switching off a domain does nothing to its
flops. Three small simulation models stand in for what silicon does:

* `pm_pd_reg` (every flop in a switchable domain): when the supply drops its
  contents become random; on power-up they stay random unless reset is held.
* `pm_pd_out` (every output pin of a switchable domain): while the supply is
  off the pin carries a new random value every cycle. Only an isolation cell
  stops that from reaching powered logic. This is what UPF-aware simulators call
  corruption.
* The power switches in `dv/tb/pm_ifs.sv` take 30-400 ns to ramp and finish a
  transition once it has started: a switch that began turning off reaches off
  (and reports it) before it can turn on again.

Together they turn the classic power bugs into wrong data or an assertion
instead of silent passes:

* a missing isolation cell lets garbage into the FIFO,
* a missing retention save or restore changes every later output, because
  both domains' outputs depend on retained state (A's running context and
  sequence number, B's running count),
* releasing reset in the wrong order leaves random state behind.

Under synthesis (`SYNTHESIS` defined) `pm_pd_reg` is a plain flop and
`pm_pd_out` a wire.

## Two places where the testbench was too forgiving

The seeded-bug campaign checks the testbench as much as the RTL. Two mutants
showed it was letting bugs through:

1. **A missing isolation cell survived every run.** The domain's FIFO write was
   `valid && clk_on`, and `clk_on` is low whenever the domain is off, so an
   unpowered domain drove a clean 0, which no real domain does. Adding `pm_pd_out`
   (random values on the pins of an unpowered domain) made the mutant fail in
   every run, through `a_iso_a_clamps` and the scoreboard.
2. **Trusting a stale power-good was caught in 1 run out of 16.** If the enable
   came back during a ramp-down, the old switch model simply stayed on, so
   trusting the stale "power good" did no harm in simulation. Two changes fixed
   that. The switch model now finishes a transition it has started. The POR
   test also gained a directed step: with slow switches, it asks for ON right
   after a power-on reset, while the switch is still turning off. The
   unmutated design waits for power-good to fall; the mutant enables the clock
   and `a_no_clock_without_power` fires, on every seed.

## The scoreboard

The reference model replays domain A's mixing function and domain B's running
count for every word the source handed over, in order, and compares each word
the sink receives. It also knows when state is legitimately lost (OFF without
retention, FAULT recovery, power-on reset) and resets its own model at the
same points. "Every word in came out exactly once, correctly transformed" is
checked across every transition, under random clock ratios and back-pressure.

## Four bugs found in my own RTL

All four are realistic, and all four are now seeded bugs that the campaign
must catch again.

1. **Stale idle.** The controller set STOP and then waited for the domain's
   idle flag. But idle came back through a synchronizer, so the first
   reading could be from before STOP arrived: the domain was idle, accepted
   one more word, and was then isolated with that word inside it.
   `a_quiesced_before_isolation` fired on seed 2944. Fix: the domain reports
   *quiesced* (stop seen AND idle), which cannot be stale.
2. **Stale power-good after power-on reset.** A power-on reset in the middle
   of a transition puts the controller back in OFF, but the power switch is a
   separate piece of hardware and was still ramping down. The next power-up
   saw the old "power good", enabled the clock, and the supply then collapsed
   under a running domain (`a_clock_needs_power`). Fix: power-up first waits
   for power-good to read low, then requests power. The POR test now
   recreates this on purpose on every seed (see above).
3. **Writing a full FIFO.** Domain A held its FIFO write high while the FIFO
   was full. The FIFO ignored the write, so data was fine, but the interface
   contract was broken (`a_no_write_when_full`, found only in the gating test,
   where the sink is slow).

4. **Isolation not safe at power-on.** Found by a clean-clone `make run`
   on seed 1, a seed the regression list does not contain. Until the first
   `clk_aon` edge applies reset, the controller's `iso` outputs hold random
   power-up values while domain B is unpowered and driving garbage, so a
   word appeared at the sink at 9 ns. Fix: `iso_cell = iso | !por_n`, so the
   clamps hold from time zero without needing a clock. Checked by
   `a_clamped_during_por_a/b`, which no reset disables.

Bugs 1 and 2 never showed up in the directed smoke test. They needed a random
clock ratio and a reset at the wrong moment, which is the argument for
randomizing clocks per seed.

## Clock gating without losing words

When the gate closes, the domain sees no clock edge. If its READY was high
in that cycle, the source thinks the word was taken but the domain never
captured it. So every handshake on a gated domain is qualified with the
synchronized enable that drives the ICG latch (`clk_on`): READY, FIFO write
and output VALID all drop in the same cycle the gate closes.
At system level the controller already guarantees it: it gates a clock only
after the domain is stopped and drained, and releases stop only after the
clock is back (`a_gated_domain_is_stopped` checks this). So the
`ready-ignores-gate` mutant cannot be observed through this controller and is
reported as equivalent. The qualification stays in the RTL so the domain is
safe on its own, for example with a controller that gates first and stops
later.

## Questions to expect

* *Why put the FIFO on the always-on supply?* So data in flight survives
  either side powering down, and the controller only needs to quiesce the
  domains, not drain the FIFO.
* *Why a four-phase handshake for save and restore?* A pulse can be missed
  by a slower destination clock; a level request held until acknowledged
  cannot.
* *What would change with UPF?* The isolation, retention and power-switch
  cells would come from the power intent instead of the RTL, and a
  power-aware simulator would do the corruption that `pm_pd_reg` models. The
  assertions would stay.
* *What is not covered?* Real analog ramps, in-rush current and
  metastability (synchronizers are modelled as ideal two-flop delays here;
  the CDC repository injects metastability).
