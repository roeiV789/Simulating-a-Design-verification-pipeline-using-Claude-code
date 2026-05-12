# Verification Pipeline — Agentic Run Log
_Run date: 2026-05-12_

---

## Stage 0 — Setup (Verification Manager)

- Created directories: `verification/specs/`, `verification/testbenches/`, `verification/fv_tests/`
- Initialized `verification/progress_report.md` with all modules in "Pending" state

---

## Stage 1 — Feature Extraction

**3 DV Engineer agents launched in parallel.**

### DV Engineer — fifo.sv
**Output:** `verification/specs/fifo_spec.json`

Produced a fully populated JSON specification covering:
- 3 parameters (DATA_WIDTH, DEPTH, THRESHOLD) with defaults and descriptions
- 10 ports with directions, widths, and plain-English descriptions
- Clocking block: posedge clk, active-low asynchronous reset on rst_n
- 8 functional behavior entries covering reset, write, read, count tracking, all three flags, and simultaneous read/write
- Valid ranges for count, both pointers, w_data, and all three parameters — including the power-of-2 constraint on DEPTH and the bounds constraint on THRESHOLD
- 3 state flag definitions (full, empty, almost_full) with their exact combinational conditions
- 10 edge cases including write-while-full, read-while-empty, simultaneous read/write, r_data one-cycle latency, almost_full threshold boundary transitions, almost_full==full when THRESHOLD==DEPTH, pointer wrap-around and the power-of-2 hazard, count overflow/underflow protection, reset recovery, and asynchronous reset mid-cycle behavior

### DV Engineer — alu.sv
**Output:** `verification/specs/alu_spec.json`

Produced a fully populated JSON specification covering:
- 1 parameter (WIDTH) with default and description
- 5 ports (a, b, op, result, zero, overflow) with directions, widths, and descriptions
- Clocking: marked fully combinational with no clock, reset, or edge
- All 6 defined op codes plus both undefined codes (6 and 7) documented explicitly
- 7 plain-English functional behavior paragraphs covering always_comb block, flag logic, and unsigned treatment
- Per-signal range descriptions including note that op 6/7 are accepted but undefined
- Precise trigger conditions for both `zero` and `overflow` flags
- 10 edge cases including all five key hazards (overflow-only-for-ADD, SLT 1-bit literal width, silent default zero, unsigned-only arithmetic, zero behavior for out-of-range op) plus five additional boundary conditions

### DV Engineer — arbiter.sv
**Output:** `verification/specs/arbiter_spec.json`

Produced a fully populated specification covering:
- All 4 ports with widths, directions, and descriptions
- Clocking: posedge, active-low asynchronous reset
- Arbitration scheme: round-robin, 4 requesters, 1-cycle grant latency, with exact rotating-window priority rule documented
- 8 functional behavior entries covering reset, idle, single-request, multi-request, pointer update, grant registration, mutual exclusion, and the case(1'b1) construct
- Valid ranges for req, gnt, and the internal pointer register
- 9 edge cases including non-constant bit-select synthesizability concern, all-zero req behavior, all-ones req, self-grant lowest-priority starvation hazard, one-cycle grant latency, sticky-req post-grant starvation, pointer wrap-around, reset-to-normal priority ordering, and simultaneous reset-with-active-req

---

## Stage 2 — Testbench Generation

**3 Test Engineer agents launched in parallel.**

### Test Engineer — fifo.sv
**Output:** `verification/testbenches/fifo_tb.sv`

Generated a self-checking testbench with 14 labelled test groups covering all 10 required edge cases plus additional wrap-around and burst mode tests. Key design decisions:
- `check()` task prints `[PASS]` or `[FAIL]` and maintains running pass/fail counters
- Clock: 10ns period
- Covers: reset sequence, write/read nominal, write-while-full (data must not change), read-while-empty (r_data must not change), simultaneous read+write at count=1 and count=DEPTH-1, r_data one-cycle latency (samples one cycle after r_en), almost_full assertion at THRESHOLD boundary, almost_full deassertion, full fill-and-drain ordering verification, reset mid-operation, back-to-back burst, pointer wrap-around
- 100 µs simulation timeout guard in a forked thread

### Test Engineer — alu.sv
**Output:** `verification/testbenches/alu_tb.sv`

Generated a standalone combinational testbench with 17+ test cases covering all 6 operations plus edge cases. Key design decisions:
- `check_result` task drives a, b, op, waits #1 for combinational settling, then compares result, zero, overflow against expected values; calls `$error` on mismatch
- Test 13 (SLT upper-bits zero-extension) handled in a dedicated block that directly inspects result[WIDTH-1:1] and result[0] separately
- Covers: ADD with/without overflow, ADD boundary (a=MAX, b=0), SUB underflow (overflow must stay 0), SUB a==b, AND/OR/XOR nominal and zero cases, SLT less-than/greater-than/equal, SLT upper-bit check, undefined op=6 and op=7
- Scoreboard (tests_run, tests_passed, tests_failed) accumulated and printed in final summary

### Test Engineer — arbiter.sv
**Output:** `verification/testbenches/arbiter_tb.sv`

Generated a self-checking testbench with 12 test groups covering all key arbitration scenarios. Key design decisions:
- Clock: 10ns period
- All gnt checks performed ONE cycle after asserting req (registered output latency)
- Covers: reset, single-requester grants for each of 4 indices, all-simultaneous-req fairness rotation (4 cycles), priority-window verification after pointer advance, self-grant (pointer stays), no-request idle, req deassertion before grant, hold-after-grant priority demotion, pointer wrap-around at boundary, reset during arbitration, sequential single-requester grants
- `check_onehot` helper verifies gnt is either all-zero or one-hot

---

## Stage 3 — FV Analysis

**3 FV Engineer agents launched in parallel. Each agent read the RTL, existing testbench, and spec before writing tests.**

### FV Engineer — fifo.sv
**Output:** `verification/fv_tests/fifo_fv.sv` (559 lines, 3 checker modules)

Testbench gap analysis: the existing fifo_tb.sv is well-written (14 tests) but has three specific blind spots.

**FLAW 1 — r_data uninitialized after reset (Severity: HIGH)**
The read `always_ff` block resets `r_ptr` to zero but contains no reset assignment for `r_data`. After `rst_n` de-asserts, `r_data` holds its power-on indeterminate value (X in simulation; silicon-implementation-defined in hardware). The simulation testbench captures `r_data` immediately after reset and compares it to itself, so the X==X comparison trivially passes and the flaw is invisible. Any downstream consumer that samples `r_data` before the first valid read will silently operate on garbage data.
_Recommended fix:_ Add `r_data <= '0;` inside the `if (!rst_n)` branch of the read `always_ff` block.

**FLAW 2 — Pointer aliasing for non-power-of-2 DEPTH (Severity: HIGH)**
The write and read pointers are declared as `[$clog2(DEPTH)-1:0]`, which makes them wide enough to index 2^$clog2(DEPTH) locations. When DEPTH is not a power of 2 (e.g., DEPTH=12), pointers can legally reach indices 12-15 — phantom memory locations outside the intended depth. The count logic stops new writes at count==DEPTH, but the pointer can march through the phantom zone on prior fills and alias back to slot 0, corrupting previously written data. The testbench uses DEPTH=16 exclusively, providing zero coverage of this class of bugs.
_Recommended fix:_ Add a compile-time `$fatal` check that DEPTH must be a power of 2, or replace bare increment with modulo-wrap.

**FLAW 3 — Silent write data loss on full+concurrent-read boundary (Severity: MEDIUM-HIGH)**
When the FIFO is full and a producer asserts `w_en=1` on the same cycle a consumer asserts `r_en=1`, the RTL correctly decrements count (read succeeds) but the write is silently dropped with no acknowledgement. A one-shot producer permanently loses the datum with no error indication. The testbench exercises simultaneous read+write at count=DEPTH-1 and count=1, but never at count=DEPTH (full=1), leaving this boundary completely uncovered.
_Recommended fix:_ Add a `w_ack` output (`assign w_ack = w_en && !full;`) or convert to a valid/ready handshake.

---

### FV Engineer — alu.sv
**Output:** `verification/fv_tests/alu_fv.sv` (3 checker modules with SVA properties)

**FLAW 1 — SUB underflow: no status flag (Severity: HIGH)**
When `op=SUB` and `b > a`, the result wraps modulo 2^WIDTH (unsigned underflow/borrow). The `overflow` output is hardwired to 0 for all SUB operations — no `borrow`, `underflow`, or `carry_out` signal exists. A downstream unit cannot distinguish a legitimately small SUB result from a wrapped one. The simulation testbench validates `exp_overflow=0` for all SUB cases, but this validates the missing flag rather than flagging the architectural gap. For WIDTH=8, 32,640 of 65,536 SUB input pairs produce invisible underflow events.
_Recommended fix:_ Add `output logic underflow` and assign `assign underflow = (op == 3'b001) && (b > a);`

**FLAW 2 — ADD overflow formula: unsigned-only, no signed coverage (Severity: MEDIUM)**
The RTL overflow formula `(op == 3'b000) && (result < a)` is correct for unsigned overflow, but the equivalence with `result < b` is never formally proved. There is no signed overflow detection: if the ALU is used in a two's-complement signed context, positive+positive producing a negative MSB flip (or vice versa) is entirely undetected. The formula's correctness is implicit rather than bounded.
_Recommended fix:_ Document the unsigned-only contract. If signed support is needed, add a signed_overflow output with two's-complement V-flag logic.

**FLAW 3 — SLT zero-flag semantic inversion creates control-logic hazard (Severity: HIGH — integration risk)**
For `op=SLT`, the comparison result lives in `result[0]`. The `zero` flag asserts when result=0, meaning `zero=1` signals "NOT less than" (a ≥ b) and `zero=0` signals "less than" (a < b). Any branch-control unit using `zero==1` as the BLT branch condition will branch when a ≥ b — the exact opposite of intended behavior. Additionally, `result[WIDTH-1:1]` is always 0 (1-bit literal zero-extended).
_Recommended fix:_ Add `output logic cmp_true` driven by `assign cmp_true = (op==3'b101) ? result[0] : 1'b0;` to provide an unambiguous branch-taken signal.

---

### FV Engineer — arbiter.sv
**Output:** `verification/fv_tests/arbiter_fv.sv` (525 lines, 3 checker modules)

**FLAW 1 — Unbounded starvation of req[pointer] (Severity: HIGH)**
The `case(1'b1)` priority chain evaluates the self-grant arm (`req[pointer]`) last, after the three "advancing" arms. If any one of the other three requesters continuously asserts its req bit, the `req[pointer]` arm is never reached and that requester is indefinitely starved. This is a fundamental liveness violation. The testbench tests at most 4 consecutive all-req cycles; a starvation scenario requires an unbounded execution trace that simulation cannot prove. SVA property `p_starvation_fv1` encodes the liveness requirement as a bounded-response property; a formal engine will return a counterexample of arbitrary depth.
_Recommended fix:_ Change `pointer <= pointer` to `pointer <= (pointer+1)%4` in the self-grant arm.

**FLAW 2 — gnt one-hot not verified as a global invariant (Severity: HIGH)**
While the `case(1'b1)` structure appears to enforce mutual exclusion by construction, formal verification is required to confirm this holds across ALL reachable states: the reset-to-running transition edge, every cycle where `req=4'b0000`, and any unexpected pointer state reachable via formal's free-variable initialization. The testbench calls `check_onehot()` at approximately 10 specific hand-chosen time-points — never as a continuous cycle-by-cycle invariant, never immediately after `rst_n` de-assertion, never during multi-cycle req=0 idle stretches with arbitrary pointer values.
_Recommended fix:_ Add SVA invariant `assert property (@(posedge clk) $onehot0(gnt));` to the RTL or bind block.

**FLAW 3 — Pointer lock on self-grant causes fairness inversion for late arrivals (Severity: MEDIUM)**
When only one requester is active, the self-grant arm fires and holds `pointer` constant (`pointer <= pointer`). After K consecutive self-grant cycles, the pointer anchors at that requester's index. When new requesters arrive later, the originally-locked requester is immediately demoted to the lowest-priority "self" position, directly triggering the starvation in Flaw 1. This pointer-lock and late-arrival interaction creates systematic priority inversion invisible in short simulation windows. No test accumulates multiple consecutive self-grant cycles and then measures grant latency for a new requester vs. the locked one.
_Recommended fix:_ Same as Flaw 1 fix — always advance pointer on every grant including self-grants, ensuring fair rotation even for single-requester scenarios.

---

## Stage 4 — Final Summary

Verification Manager compiled all agent findings into `verification/progress_report.md`.

**Overall verdict: ALL THREE MODULES REQUIRE RTL REWORK.**

| Priority | Module | Flaw | Severity |
|----------|--------|------|----------|
| 1 | arbiter.sv | Pointer never advances on self-grant (starvation + fairness inversion) | HIGH |
| 2 | alu.sv | SLT zero-flag semantic inversion (control-logic hazard) | HIGH |
| 3 | alu.sv | SUB underflow undetected | HIGH |
| 4 | fifo.sv | r_data uninitialized after reset | HIGH |
| 5 | fifo.sv | Pointer aliasing for non-power-of-2 DEPTH | HIGH |
| 6 | fifo.sv | Silent write data loss at full boundary | MEDIUM-HIGH |
| 7 | arbiter.sv | gnt one-hot not formally proven | HIGH |
| 8 | alu.sv | ADD overflow formula not formally bounded / no signed overflow | MEDIUM |
| 9 | arbiter.sv | Pointer lock fairness inversion on late arrivals | MEDIUM |
