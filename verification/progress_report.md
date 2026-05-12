# Verification Progress Report
_Last updated: Stage 4 — Complete | 2026-05-12_

## Per-Module Status

| Module      | DV Engineer | Test Engineer | FV Engineer |
|-------------|-------------|---------------|-------------|
| fifo.sv     | Complete    | Complete      | Complete    |
| alu.sv      | Complete    | Complete      | Complete    |
| arbiter.sv  | Complete    | Complete      | Complete    |

**Overall verdict: ALL THREE MODULES REQUIRE RTL REWORK before tapeout sign-off.**

## Stage Notes

### Stage 1 — Feature Extraction
- **fifo.sv**: Complete — 3 parameters, 10 ports, 10 edge cases documented. Key finding: DEPTH must be power-of-2; r_data has 1-cycle registered latency; no error on overflow/underflow writes.
- **alu.sv**: Complete — 6 defined + 2 undefined ops. Key finding: overflow flag is ADD-only (SUB borrow silently dropped); SLT result is 1-bit literal zero-extended to WIDTH bits.
- **arbiter.sv**: Complete — round-robin, 1-cycle grant latency, 9 edge cases. Key finding: case(1'b1) with non-constant bit-select may be non-synthesizable on some tools; self-grant lowest priority.

### Stage 2 — Testbench Generation
- **fifo.sv**: Complete — 14 test groups covering reset, write/read, simultaneous ops, almost_full boundary, burst, wrap-around. Self-checking with pass/fail counters.
- **alu.sv**: Complete — 17+ test cases covering all 6 ops, overflow boundary, SLT upper-bit zero-extension, undefined op codes. Combinational testbench with #1 propagation delay.
- **arbiter.sv**: Complete — 12 test groups covering reset, single/multi-request, fairness rotation, self-grant, wrap-around, hold-after-grant. One-cycle latency correctly handled.

### Stage 3 — FV Analysis
- **fifo.sv**: Complete — 3 flaws found; `r_data` uninitialized after reset; non-power-of-2 DEPTH causes pointer aliasing; silent write data loss when full+concurrent-read.
- **alu.sv**: Complete — 3 flaws found; SUB underflow completely undetected; ADD overflow formula correctness not formally bounded; SLT zero-flag semantic inversion is a control-logic hazard.
- **arbiter.sv**: Complete — 3 flaws found; unbounded starvation of `req[pointer]` proven; gnt one-hot not verified as global invariant; pointer-lock on self-grant causes fairness inversion on late arrivals.

---

## Final Summary (For Logic Design Team)

**Date:** 2026-05-12  
**Prepared by:** Verification Manager  
**Verdict: NEEDS REWORK — 9 logic issues across 3 modules. 4 are HIGH severity.**

---

### `fifo.sv` — synchronous_fifo

#### Flaw 1 — `r_data` not initialized on reset *(Severity: HIGH)*
The `always_ff` read block resets `r_ptr` to zero but does not reset `r_data`. After `rst_n` de-asserts, `r_data` holds power-on indeterminate value (X in simulation). Any consumer that samples `r_data` before the first valid read will silently receive garbage.

**Required fix:**
```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        r_ptr  <= '0;
        r_data <= '0;   // ADD THIS LINE
    end else if (r_en && !empty) begin
```

#### Flaw 2 — Pointer aliasing for non-power-of-2 DEPTH *(Severity: HIGH)*
`w_ptr` and `r_ptr` are `$clog2(DEPTH)` bits wide and rely on natural unsigned overflow to wrap. When DEPTH is not a power of 2, pointers can legally index phantom memory slots beyond DEPTH-1, corrupting FIFO ordering. The RTL has no compile-time check.

**Required fix:** Add a `$fatal` compile-time guard:
```systemverilog
initial begin
    if (2**$clog2(DEPTH) !== DEPTH)
        $fatal(1, "DEPTH must be a power of 2");
end
```
Or use modulo wrap: `w_ptr <= (w_ptr == DEPTH-1) ? '0 : w_ptr + 1'b1;`

#### Flaw 3 — Silent write data loss at full+simultaneous-read boundary *(Severity: MEDIUM-HIGH)*
When `full=1`, `w_en=1`, and `r_en=1` simultaneously, count decrements (read succeeds) but the write is silently dropped with no acknowledgement. One-shot producers permanently lose their datum. No error, no backpressure, no `w_ack` output exists.

**Required fix:** Add `output logic w_ack` driven by `assign w_ack = w_en && !full;` to give producers explicit write acceptance confirmation.

---

### `alu.sv` — simple_alu

#### Flaw 1 — SUB underflow is completely silent *(Severity: HIGH)*
The `overflow` flag is computed only for ADD (`op==3'b000`). When `op=SUB` and `b > a`, the result wraps (unsigned underflow/borrow) with no flag asserted. Downstream logic cannot distinguish a valid small result from a wrapped one. 32,640 out of 65,536 SUB input pairs trigger invisible underflow.

**Required fix:**
```systemverilog
output logic underflow   // add to port list
assign underflow = (op == 3'b001) && (b > a);
```

#### Flaw 2 — ADD overflow formula correctness not formally bounded *(Severity: MEDIUM)*
The formula `(op==3'b000) && (result < a)` is correct for unsigned overflow, but the equivalence with `result < b` is never formally stated. No signed overflow detection exists. If the ALU is used in a signed context, two's-complement sign-bit flip (V-flag) is entirely undetected.

**Required fix:** Document unsigned-only contract in the interface spec. If signed support is needed, add: `assign signed_overflow = (op==3'b000) && (~a[WIDTH-1] & ~b[WIDTH-1] & result[WIDTH-1]) | (a[WIDTH-1] & b[WIDTH-1] & ~result[WIDTH-1]);`

#### Flaw 3 — SLT zero-flag is semantically inverted for control logic *(Severity: HIGH — integration risk)*
For `op=SLT`, the comparison result is `result[0]`. The `zero` flag asserts when result=0, meaning `zero=1` signals "NOT less than" (a ≥ b) and `zero=0` signals "less than" (a < b). Any branch-control unit using `zero==1` as the BLT condition will branch when a ≥ b — the opposite of intended. Upper bits `result[WIDTH-1:1]` are always 0 (1-bit literal zero-extended).

**Required fix:** Add an explicit comparison output to avoid the semantic inversion:
```systemverilog
output logic cmp_true   // add to port list
assign cmp_true = (op == 3'b101) ? result[0] : 1'b0;
```

---

### `arbiter.sv` — rr_arbiter

#### Flaw 1 — Unbounded starvation of `req[pointer]` *(Severity: HIGH)*
The self-grant arm (`req[pointer]`) is always the last case arm evaluated. If ANY other requester continuously asserts req, the requester at index `pointer` is permanently starved. This violates the round-robin fairness contract. Formal verification confirms this starvation trace exists with unbounded depth.

**Required fix (critical):** Change the self-grant arm so the pointer advances:
```systemverilog
req[pointer]: begin
    gnt[pointer] <= 1'b1;
    pointer <= (pointer + 1) % 4;   // CHANGE: was `pointer <= pointer`
end
```

#### Flaw 2 — gnt one-hot guarantee not formally verified *(Severity: HIGH)*
While the `case(1'b1)` structure implies mutual exclusion, it is not proven as a global RTL invariant. Formal tools may find reachable states (particularly at reset-to-running boundary or with specific pointer initialization) where two grant bits could simultaneously assert. A two-hot grant would cause bus conflicts or double-resource allocation.

**Required fix:** Add an SVA invariant to the RTL or bind block:
```systemverilog
assert property (@(posedge clk) $onehot0(gnt));
```

#### Flaw 3 — Pointer lock on self-grant causes fairness inversion for late arrivals *(Severity: MEDIUM)*
When only one requester is active, the self-grant arm fires and holds `pointer` constant. After K consecutive self-grant cycles, the pointer anchors at that requester's index. When new requesters arrive later, the previously-locked requester is immediately demoted to the lowest-priority "self" position, potentially triggering Flaw 1 starvation. The pointer-lock and late-arrival interaction creates systematic priority inversion invisible in short simulations.

**Required fix:** Same as Flaw 1 fix — always advance the pointer on every grant including self-grants. This ensures fair rotation even for single-requester scenarios.

---

## Recommended Priority for RTL Fixes

| Priority | Module | Flaw | Severity |
|----------|--------|------|----------|
| 1 | arbiter.sv | Pointer never advances on self-grant (causes starvation + fairness inversion) | HIGH |
| 2 | alu.sv | SLT zero-flag semantic inversion (control-logic hazard) | HIGH |
| 3 | alu.sv | SUB underflow undetected | HIGH |
| 4 | fifo.sv | r_data uninitialized after reset | HIGH |
| 5 | fifo.sv | Pointer aliasing for non-power-of-2 DEPTH | HIGH |
| 6 | fifo.sv | Silent write data loss at full boundary | MEDIUM-HIGH |
| 7 | arbiter.sv | gnt one-hot not formally proven | HIGH |
| 8 | alu.sv | ADD overflow formula not formally bounded / no signed overflow | MEDIUM |
| 9 | arbiter.sv | Pointer lock fairness inversion | MEDIUM |
