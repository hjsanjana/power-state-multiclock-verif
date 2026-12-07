# Regression

48/48 runs passed, 30432 words checked, 1944 power-state transitions, 200 illegal requests rejected, 0 assertion failures.

## Functional coverage: 20/20 bins

| bin | hits |
|---|---|
| transition ON>A_GATED | 633 |
| transition A_GATED>ON | 626 |
| transition ON>A_RET | 199 |
| transition A_RET>ON | 136 |
| transition A_RET>ALL_RET | 76 |
| transition ALL_RET>A_RET | 24 |
| transition ALL_RET>ON | 46 |
| transition ON>OFF | 45 |
| transition OFF>ON | 147 |
| transition FAULT>OFF | 12 |
| illegal request rejected | 200 |
| every illegal request refused in every state | 6 |
| request while busy rejected | 48 |
| power-switch timeout -> FAULT | 12 |
| power-on reset during a transition | 22 |
| power-up while the switch is still ramping down | 18 |
| clock gated with words in flight | 518 |
| clk_a faster than clk_b | 35 |
| clk_b faster than clk_a | 13 |
| clk_aon slower than both | 42 |

## Transition latency (power-switch ramps of 30-400 ns included)

| transition | count | mean ns | max ns |
|---|---|---|---|
| ALL_RET>A_RET | 24 | 677 | 1128 |
| ALL_RET>ON | 42 | 1409 | 2031 |
| A_GATED>ON | 626 | 89 | 161 |
| A_RET>ALL_RET | 71 | 760 | 1128 |
| A_RET>ON | 132 | 576 | 903 |
| FAULT>OFF | 12 | 562 | 738 |
| OFF>ON | 135 | 1107 | 1425 |
| ON>A_GATED | 633 | 177 | 405 |
| ON>A_RET | 189 | 657 | 1128 |
| ON>OFF | 32 | 1289 | 1870 |

## SVA cover points

| cover | hits |
|---|---|
| c_fault | 594 |
| c_quiesce_wait | 3893 |
| c_saved_and_restored | 252 |
| c_write_blocked_full | 31852 |

## Runs

| run | result | clocks | words | transitions |
|---|---|---|---|---|
| pm_busy_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 137 | 9 |
| pm_busy_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 200 | 10 |
| pm_busy_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 193 | 10 |
| pm_busy_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 132 | 9 |
| pm_busy_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 156 | 10 |
| pm_busy_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 334 | 9 |
| pm_fault_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 231 | 7 |
| pm_fault_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 368 | 7 |
| pm_fault_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 399 | 7 |
| pm_fault_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 276 | 7 |
| pm_fault_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 336 | 7 |
| pm_fault_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 796 | 7 |
| pm_gating_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 629 | 81 |
| pm_gating_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 956 | 81 |
| pm_gating_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 700 | 81 |
| pm_gating_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 557 | 81 |
| pm_gating_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 584 | 81 |
| pm_gating_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 1736 | 81 |
| pm_por_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 503 | 15 |
| pm_por_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 788 | 15 |
| pm_por_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 784 | 15 |
| pm_por_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 559 | 15 |
| pm_por_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 614 | 15 |
| pm_por_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 1644 | 15 |
| pm_quiesce_test_1967 | PASS | clk_aon 11.00 ns, clk_a 14.01 ns, clk_b 4.00 ns (a:b ratio 0.29), ramp 30-400 ns, 30 transitions | 642 | 153 |
| pm_quiesce_test_2944 | PASS | clk_aon 11.97 ns, clk_a 14.58 ns, clk_b 4.00 ns (a:b ratio 0.27), ramp 30-400 ns, 30 transitions | 797 | 155 |
| pm_quiesce_test_3921 | PASS | clk_aon 11.20 ns, clk_a 13.21 ns, clk_b 4.00 ns (a:b ratio 0.30), ramp 30-400 ns, 30 transitions | 944 | 157 |
| pm_quiesce_test_4898 | PASS | clk_aon 11.70 ns, clk_a 15.43 ns, clk_b 4.00 ns (a:b ratio 0.26), ramp 30-400 ns, 30 transitions | 688 | 145 |
| pm_quiesce_test_5875 | PASS | clk_aon 11.13 ns, clk_a 17.15 ns, clk_b 4.00 ns (a:b ratio 0.23), ramp 30-400 ns, 30 transitions | 507 | 155 |
| pm_quiesce_test_990 | PASS | clk_aon 10.77 ns, clk_a 12.62 ns, clk_b 4.00 ns (a:b ratio 0.32), ramp 30-400 ns, 30 transitions | 880 | 147 |
| pm_random_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 822 | 27 |
| pm_random_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 1062 | 25 |
| pm_random_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 1145 | 29 |
| pm_random_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 768 | 26 |
| pm_random_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 693 | 23 |
| pm_random_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 1697 | 29 |
| pm_retention_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 383 | 21 |
| pm_retention_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 513 | 21 |
| pm_retention_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 483 | 22 |
| pm_retention_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 364 | 19 |
| pm_retention_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 397 | 23 |
| pm_retention_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 1197 | 20 |
| pm_smoke_test_1967 | PASS | clk_aon 32.24 ns, clk_a 7.08 ns, clk_b 16.82 ns (a:b ratio 2.38), ramp 30-400 ns, 30 transitions | 311 | 12 |
| pm_smoke_test_2944 | PASS | clk_aon 25.86 ns, clk_a 6.76 ns, clk_b 9.25 ns (a:b ratio 1.37), ramp 30-400 ns, 30 transitions | 428 | 12 |
| pm_smoke_test_3921 | PASS | clk_aon 15.64 ns, clk_a 6.04 ns, clk_b 8.54 ns (a:b ratio 1.41), ramp 30-400 ns, 30 transitions | 429 | 12 |
| pm_smoke_test_4898 | PASS | clk_aon 18.57 ns, clk_a 8.17 ns, clk_b 13.17 ns (a:b ratio 1.61), ramp 30-400 ns, 30 transitions | 369 | 12 |
| pm_smoke_test_5875 | PASS | clk_aon 14.00 ns, clk_a 6.10 ns, clk_b 10.75 ns (a:b ratio 1.76), ramp 30-400 ns, 30 transitions | 356 | 12 |
| pm_smoke_test_990 | PASS | clk_aon 25.89 ns, clk_a 3.92 ns, clk_b 3.34 ns (a:b ratio 0.85), ramp 30-400 ns, 30 transitions | 945 | 12 |
