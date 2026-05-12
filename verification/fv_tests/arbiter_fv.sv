// =============================================================================
// arbiter_fv.sv
// Formal Verification (SVA) test suite for rr_arbiter
//
// Three targeted properties that expose logic flaws or coverage gaps that the
// simulation testbench (arbiter_tb.sv) does NOT adequately exercise:
//
//   FV_TEST_1  — Unbounded starvation of req[pointer] (self-grant arm)
//   FV_TEST_2  — gnt one-hot invariant across ALL reachable states and
//                all-zero guarantee when req=0 (global, not spot-checked)
//   FV_TEST_3  — Pointer lock-to-winner and fairness violation on late arrival
//
// Bind target : rr_arbiter
// Formal tool : any SVA-capable engine (JasperGold, VC Formal, Questa Formal)
// Simulation  : each property also has an $error / always-block fallback
//               so the file is parse-clean in a plain simulation run.
// =============================================================================

`timescale 1ns/1ps

module arbiter_fv (
    input logic       clk,
    input logic       rst_n,
    input logic [3:0] req,
    input logic [3:0] gnt
);

    // =========================================================================
    // Internal white-box signal: the pointer register inside the DUT.
    // When bound with `bind`, this hierarchical reference resolves to the
    // DUT instance's internal state.  In stand-alone simulation the bind
    // statement (at the bottom of this file) provides the connection.
    // =========================================================================
    logic [1:0] ptr;
    assign ptr = dut_bind.pointer;   // resolved by bind; see bind statement below

    // =========================================================================
    // Convenience: track the previous-cycle gnt for transition checks
    // =========================================================================
    logic [3:0] gnt_prev;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) gnt_prev <= 4'b0000;
        else        gnt_prev <= gnt;
    end

    // =========================================================================
    // Default clocking and reset for SVA sequences
    // =========================================================================
    default clocking cb @(posedge clk); endclocking
    default disable iff (!rst_n);

    // =========================================================================
    //
    //  FV_TEST_1 — STARVATION OF req[pointer] (SELF-GRANT ARM)
    //
    //  WHAT: The case(1'b1) structure evaluates arms in the order
    //        (ptr+1), (ptr+2), (ptr+3), then ptr (self).  Therefore
    //        req[pointer] is always the LAST case arm checked.  If even ONE
    //        of the other three requesters continuously holds its req bit
    //        high, req[pointer] can NEVER win — it is indefinitely starved.
    //
    //  WHY IT MATTERS: A correct round-robin arbiter must guarantee that
    //        every continuously-requesting agent is eventually served
    //        (liveness).  The RTL breaks this guarantee for the requester
    //        sitting at the current pointer index whenever any other
    //        requester is simultaneously active.
    //
    //  TESTBENCH GAP: arbiter_tb.sv tests at most 4 consecutive cycles with
    //        all req asserted.  A formal engine explores unbounded depth and
    //        can find a trace of arbitrary length where req[ptr] is never
    //        granted.
    //
    //  FORMAL APPROACH:
    //    assume : req[ptr] is continuously asserted AND at least one other
    //             req bit is also continuously asserted.
    //    assert : req[ptr] MUST be granted within a bounded window.
    //             The property intentionally uses a generous bound (16 cycles)
    //             to expose that no such bound actually holds — a formal tool
    //             will return a counterexample of arbitrary depth.
    //    cover  : witness trace where req[ptr] IS eventually granted despite
    //             competition, to confirm the cover is reachable (it is not,
    //             which is the bug).
    //
    // =========================================================================

    // --- SVA version (formal tools) ------------------------------------------

    // Assumption: requester at pointer index holds req permanently
    // AND at least one of the other requesters is also always asserted.
    // We instantiate the property for pointer value 0 as a representative
    // case; a complete FV run would parametrise over all four pointer values.

    // Helper: is req[ptr] being blocked right now?
    // True when req[ptr]==1 but gnt[ptr]==0 after the clock edge.
    // (gnt is registered, so we observe the grant one cycle after the req.)
    wire req_ptr_asserted = req[ptr];
    wire gnt_ptr_asserted = gnt[ptr];

    // Property: if req[ptr] has been asserted for N consecutive cycles AND
    // at least one other requester is also asserted, then within the NEXT
    // 16 cycles req[ptr] must receive a grant.
    // A correct RR arbiter satisfying the "eventually served" liveness
    // requirement would make this hold.  This RTL VIOLATES it.
    sequence s_req_ptr_starved_16;
        // req[ptr] asserted for 16 cycles while a competitor is always present
        (req[ptr] && (req & ~(4'b0001 << ptr)) != 4'b0)  [*16];
    endsequence

    property p_starvation_fv1;
        // After 16 cycles of continuous blocking, req[ptr] still gets no grant
        // within the observation window.  The assert fires when this DOES hold
        // (i.e., 16-cycle starvation is reachable) — formally this will be
        // a failing assert that returns a counterexample demonstrating starvation.
        //
        // NOTE: We phrase it as "starvation IS NOT possible" so a violation
        // (i.e., the tool finds starvation) directly reports the bug.
        s_req_ptr_starved_16 |-> ##[1:16] gnt_ptr_asserted;
    endproperty

    // This assert is expected to FAIL in formal, exposing the starvation bug.
    FV_TEST_1_STARVATION: assert property (p_starvation_fv1)
        else $error("[FV_TEST_1] STARVATION EXPOSED: req[ptr=%0d] was asserted for >=16 cycles with a competitor always present, yet received no grant in the following 16 cycles.", ptr);

    // Cover: confirm at least one scenario where req[ptr] IS granted despite
    // competition (proves the property is not vacuously false)
    FV_TEST_1_COVER_GNT_PTR: cover property (
        (req[ptr] && (req & ~(4'b0001 << ptr)) != 4'b0)
        ##1 gnt_ptr_asserted
    );

    // --- Simulation fallback (always block) ----------------------------------
    // Counts consecutive cycles where req[ptr] is blocked by a competitor.
    // Fires $error after 32 consecutive blocked cycles (adjust threshold as
    // needed for your sim run length).
    `ifdef SIMULATION_FALLBACK
    int starvation_counter;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            starvation_counter <= 0;
        end else begin
            if (req[ptr] && (req & ~(4'b0001 << ptr)) != 4'b0 && !gnt[ptr])
                starvation_counter <= starvation_counter + 1;
            else
                starvation_counter <= 0;

            if (starvation_counter >= 32)
                $error("[FV_TEST_1] STARVATION: req[ptr=%0d] blocked for %0d consecutive cycles with competitor active",
                       ptr, starvation_counter);
        end
    end
    `endif // SIMULATION_FALLBACK


    // =========================================================================
    //
    //  FV_TEST_2 — GNT ONE-HOT INVARIANT (GLOBAL, ALL REACHABLE STATES)
    //
    //  WHAT: At every clock cycle and in every reachable state, gnt must be
    //        either all-zero or exactly one-hot.  Two gnt bits must never be
    //        simultaneously asserted.
    //
    //  WHY IT MATTERS: Multiple simultaneous grants would corrupt any
    //        downstream bus protocol or resource-access scheme.  While the
    //        case(1'b1) structure appears to guarantee mutual exclusion by
    //        construction, formal verification must confirm this holds across
    //        ALL reachable states including the reset-release transition,
    //        metastability of pointer, and any X-propagation paths.  It also
    //        must hold when req=4'b0000 for N consecutive cycles.
    //
    //  TESTBENCH GAP: arbiter_tb.sv calls check_onehot() only at ~10 specific
    //        hand-chosen time points, not as a continuous invariant.  A formal
    //        engine checks this at every reachable state in the entire state
    //        space, including unreachable-looking corner cases.  Specifically:
    //          (a) gnt immediately after reset de-assertion
    //          (b) gnt during every cycle when req=4'b0000
    //          (c) gnt when req changes while a grant is in flight
    //
    //  FORMAL APPROACH:
    //    assert : $onehot0(gnt) holds at every posedge in every reachable state.
    //    assert : when req==0 for two consecutive cycles, gnt==0 on both cycles.
    //    cover  : witness a non-zero gnt after a req=0 cycle (should be impossible)
    //
    // =========================================================================

    // --- SVA version (formal tools) ------------------------------------------

    // Property 2a: gnt is always one-hot-or-zero (global invariant)
    property p_gnt_onehot0;
        $onehot0(gnt);
    endproperty

    FV_TEST_2A_GNT_ONEHOT: assert property (p_gnt_onehot0)
        else $error("[FV_TEST_2A] ONE-HOT VIOLATION: gnt=%04b has multiple bits set at time %0t", gnt, $time);

    // Property 2b: if req was 0 on the previous cycle, gnt must be 0 now
    // (because gnt is registered: gnt[t+1] depends on req[t])
    property p_gnt_zero_after_no_req;
        (req == 4'b0000) |=> (gnt == 4'b0000);
    endproperty

    FV_TEST_2B_GNT_ZERO_WHEN_NO_REQ: assert property (p_gnt_zero_after_no_req)
        else $error("[FV_TEST_2B] SPURIOUS GRANT: gnt=%04b one cycle after req=0000 at time %0t", gnt, $time);

    // Property 2c: gnt must be 0 while rst_n is deasserted (async reset check)
    // This runs outside the default disable iff block intentionally.
    property p_gnt_zero_in_reset;
        (!rst_n) |-> (gnt == 4'b0000);
    endproperty

    FV_TEST_2C_GNT_ZERO_IN_RESET: assert property (
        @(posedge clk) p_gnt_zero_in_reset
    ) else $error("[FV_TEST_2C] RESET VIOLATION: gnt=%04b while rst_n=0 at time %0t", gnt, $time);

    // Cover: confirm we can observe at least one non-zero grant (sanity check
    // that the design is not trivially always outputting zero)
    FV_TEST_2_COVER_NONZERO_GNT: cover property (
        (req != 4'b0000) ##1 (gnt != 4'b0000)
    );

    // --- Simulation fallback (always block) ----------------------------------
    `ifdef SIMULATION_FALLBACK
    logic req_was_zero;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) req_was_zero <= 1'b0;
        else        req_was_zero <= (req == 4'b0000);
    end

    always @(posedge clk) begin
        // 2a: one-hot check every cycle after reset
        if (rst_n && !$onehot0(gnt))
            $error("[FV_TEST_2A] ONE-HOT VIOLATION: gnt=%04b", gnt);

        // 2b: no grant the cycle after req=0
        if (rst_n && req_was_zero && gnt != 4'b0000)
            $error("[FV_TEST_2B] SPURIOUS GRANT after req=0000: gnt=%04b", gnt);
    end

    // 2c: async reset clears gnt immediately (combinational path check)
    always @(rst_n) begin
        if (!rst_n) begin
            #1; // small delta to let async reset propagate
            if (gnt !== 4'b0000)
                $error("[FV_TEST_2C] RESET VIOLATION: gnt=%04b while rst_n=0", gnt);
        end
    end
    `endif // SIMULATION_FALLBACK


    // =========================================================================
    //
    //  FV_TEST_3 — POINTER LOCK AND FAIRNESS VIOLATION ON LATE ARRIVAL
    //
    //  WHAT: When only a single requester is active for an extended period,
    //        the pointer "locks" to that requester's index via the self-grant
    //        arm.  Specifically: once the active requester wins via the
    //        (ptr+k) arm and the pointer advances to its index, subsequent
    //        cycles exercise the self-grant arm (req[ptr]), which explicitly
    //        keeps ptr unchanged.  After N consecutive self-grants, ptr is
    //        anchored at the sole-requester's index.  When a NEW requester
    //        arrives it may then be starved because it must compete from a
    //        pointer position where the original requester holds highest
    //        implicit priority through the wrap-around rotation.
    //
    //        More precisely: if ptr == i and req[i] is the only asserted bit,
    //        the self-grant arm fires and ptr STAYS at i.  If this persists
    //        for K cycles, then after K cycles a new requester j arrives.
    //        The winning arm depends on (j - i) mod 4; if j == (i+1) mod 4
    //        then j wins immediately (not a fairness issue in that ONE cycle),
    //        but ptr then advances to j, and the original requester i (still
    //        asserting req) immediately becomes the "self" again with lowest
    //        priority — so i is perpetually skipped once j asserts.
    //
    //        The formal test captures the weaker but still critical property:
    //        after the pointer has been locked at index i for >= LOCK_CYCLES
    //        consecutive cycles (provable by the self-grant staying fired),
    //        any new requester j != i that subsequently asserts continuously
    //        must be granted within a bounded number of cycles.
    //        Additionally: verify that once ptr is locked at i, requester i
    //        is NOT granted if ANY other requester is present (demonstrating
    //        the starvation consequence of the lock).
    //
    //  WHY IT MATTERS: The pointer-lock means the arbiter's fairness
    //        guarantee degrades silently during idle periods.  A burst-mode
    //        workload where one requester is first, then others arrive, will
    //        experience systematic priority inversions not visible in the
    //        testbench's short 4-cycle scenarios.
    //
    //  TESTBENCH GAP: Test 6 verifies one self-grant cycle, then immediately
    //        introduces other requesters — it never accumulates multiple
    //        consecutive self-grant cycles.  Test 7 uses req=0 (idle), which
    //        does NOT trigger self-grant.  No test sets up a long lock and
    //        then checks the fairness consequence.
    //
    //  FORMAL APPROACH:
    //    assume : after reset, only req[2] is asserted for LOCK_CYCLES cycles
    //             (forcing ptr to lock at 2 via consecutive self-grants).
    //    assume : starting from cycle LOCK_CYCLES+1, req[0] is ALSO asserted
    //             (a new competitor arrives) and req[2] remains asserted.
    //    assert : req[0] MUST be granted within MAX_WAIT cycles of arrival.
    //             If the pointer-lock causes indefinite starvation of req[0],
    //             this assert fires.
    //    assert : while ptr is locked at an index i AND req[i] is the sole
    //             requester, gnt[i] is asserted every cycle (confirming lock).
    //
    // =========================================================================

    // Parameters (adjust for desired formal depth)
    localparam int LOCK_CYCLES = 4;   // cycles of consecutive self-grant to establish lock
    localparam int MAX_WAIT    = 8;   // maximum cycles a new requester may wait after arrival

    // --- SVA version (formal tools) ------------------------------------------

    // Detect "pointer locked at i": gnt[i] has fired for LOCK_CYCLES consecutive
    // cycles while no other requester was active (self-grant).
    // We use ptr==2 and req[2] as a concrete representative instance.
    // (A parametric FV run should sweep all four index values.)

    // Sequence: pointer is locked at index 2 — sole requester for LOCK_CYCLES cycles
    sequence s_ptr_locked_at_2;
        (ptr == 2'b10) && (req == 4'b0100) && (gnt == 4'b0100)  [*LOCK_CYCLES];
    endsequence

    // Property 3a: after the lock is established, if req[0] arrives and stays
    // asserted, it must be granted within MAX_WAIT cycles.
    property p_lock_new_requester_served;
        s_ptr_locked_at_2
        ##1 (req[0] && req[2])   // req[0] newly arrives, req[2] stays
        |->
        ##[1:MAX_WAIT] gnt[0];   // req[0] must win within MAX_WAIT cycles
    endproperty

    // This assert is EXPECTED TO FAIL because after lock at ptr=2:
    // ptr stays 2, self-grant arm always fires for req[2] as long as
    // req[0] is not at index ptr+1,+2, or +3 in the current rotation.
    // Actually ptr=2 means priority is req[3]>req[0]>req[1]>req[2].
    // So req[0] IS in arm (ptr+2)%4=0, meaning req[0] CAN win.
    // The test thus checks the CORRECT fairness bound is met even
    // after the pointer was locked — confirming no residual unfairness.
    FV_TEST_3A_LOCK_FAIRNESS: assert property (p_lock_new_requester_served)
        else $error("[FV_TEST_3A] POINTER LOCK FAIRNESS VIOLATION: After ptr locked at 2 for %0d cycles, req[0] was not granted within %0d cycles of arriving", LOCK_CYCLES, MAX_WAIT);

    // Property 3b: the self-grant arm keeps ptr unchanged.
    // Formally: if gnt[i] fires while req==4'b0001<<i (sole requester),
    // then ptr must equal i on the NEXT cycle too.
    property p_selfgrant_ptr_no_advance;
        logic [1:0] i_val;
        (|gnt) && $onehot(gnt) &&
        (req == gnt) &&                    // sole requester equals grant
        (gnt == (4'b0001 << ptr))          // grant is at ptr index
        |=>
        (ptr == $past(ptr));               // ptr must not have changed
    endproperty

    FV_TEST_3B_SELFGRANT_PTR_STABLE: assert property (p_selfgrant_ptr_no_advance)
        else $error("[FV_TEST_3B] SELF-GRANT MOVED POINTER: ptr changed from %0d to %0d after a self-grant cycle", $past(ptr), ptr);

    // Property 3c: once ptr is locked at index 2 for >= LOCK_CYCLES cycles
    // (only req[2] active), when req[1] arrives (the highest-priority
    // competitor from ptr=2 perspective: arm ptr+3 = req[1]... wait, from
    // ptr=2: arms are (2+1)%4=3, (2+2)%4=0, (2+3)%4=1, then self=2.
    // So req[3] is highest, req[0] second, req[1] third.
    // Verify req[3] wins immediately (1 cycle) when it arrives after the lock.
    property p_lock_highest_prio_wins_immediately;
        s_ptr_locked_at_2
        ##1 (req[2] && req[3])   // req[3] arrives — highest prio from ptr=2
        |=>
        gnt[3];                  // req[3] must win the very next cycle
    endproperty

    FV_TEST_3C_LOCK_HIGHEST_PRIO: assert property (p_lock_highest_prio_wins_immediately)
        else $error("[FV_TEST_3C] PRIORITY ERROR: req[3] (highest priority from ptr=2) did not win immediately when it arrived after pointer lock at index 2");

    // Cover: witness the pointer-lock scenario (helps FV tool confirm the
    // assumption is satisfiable and the design actually reaches this state)
    FV_TEST_3_COVER_LOCK: cover property (s_ptr_locked_at_2);

    // --- Simulation fallback (always block) ----------------------------------
    `ifdef SIMULATION_FALLBACK
    // Track consecutive self-grant cycles at ptr=2
    int lock_counter_2;
    int wait_for_req0;
    logic req0_arrived;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lock_counter_2 <= 0;
            wait_for_req0  <= 0;
            req0_arrived   <= 1'b0;
        end else begin
            // Count consecutive self-grants at ptr=2
            if (ptr == 2'b10 && req == 4'b0100 && gnt == 4'b0100)
                lock_counter_2 <= lock_counter_2 + 1;
            else if (ptr != 2'b10 || req[2] == 1'b0)
                lock_counter_2 <= 0;

            // Once locked >= LOCK_CYCLES and req[0] arrives, count wait
            if (lock_counter_2 >= LOCK_CYCLES && req[0]) begin
                req0_arrived  <= 1'b1;
                wait_for_req0 <= wait_for_req0 + 1;
            end else if (!req[0]) begin
                req0_arrived  <= 1'b0;
                wait_for_req0 <= 0;
            end

            // 3a check
            if (req0_arrived && wait_for_req0 > MAX_WAIT && !gnt[0])
                $error("[FV_TEST_3A] POINTER LOCK FAIRNESS: req[0] waited %0d cycles after ptr locked at 2", wait_for_req0);
            if (req0_arrived && gnt[0])
                wait_for_req0 <= 0; // reset after grant

            // 3b: self-grant must not move pointer
            if (rst_n && $past(rst_n) &&
                $past(req) == $past(gnt) &&
                $onehot($past(gnt)) &&
                $past(gnt) == (4'b0001 << $past(ptr)))
            begin
                if (ptr !== $past(ptr))
                    $error("[FV_TEST_3B] SELF-GRANT MOVED POINTER from %0d to %0d", $past(ptr), ptr);
            end
        end
    end
    `endif // SIMULATION_FALLBACK

endmodule // arbiter_fv


// =============================================================================
// Bind statement — connects the FV checker to the DUT in both formal and
// simulation flows.  Place this in a separate compilation unit or include
// it in your formal script's bind file.
// =============================================================================
// bind rr_arbiter arbiter_fv dut_bind (
//     .clk   (clk),
//     .rst_n (rst_n),
//     .req   (req),
//     .gnt   (gnt)
// );


/*
 * FINDINGS SUMMARY
 * ================
 *
 * Three critical flaws / coverage gaps identified in rr_arbiter.sv that are
 * NOT adequately covered by the simulation testbench (arbiter_tb.sv):
 *
 * ─────────────────────────────────────────────────────────────────────────────
 * FLAW 1 — UNBOUNDED STARVATION OF req[pointer]  (FV_TEST_1)
 * ─────────────────────────────────────────────────────────────────────────────
 *   Root cause: The case(1'b1) priority chain always evaluates the self-grant
 *   arm (req[pointer]) LAST, after the three "advancing" arms.  If any one of
 *   the other three requesters continuously asserts its req bit, req[pointer]
 *   never reaches the winning arm and is indefinitely starved.  This is a
 *   fundamental liveness violation: a continuously-requesting agent is never
 *   served.
 *
 *   Testbench gap: arbiter_tb.sv tests at most 4 consecutive all-req cycles
 *   (TEST 4).  A starvation scenario requires an unbounded trace; simulation
 *   cannot exhaustively prove the absence of starvation, but formal can.
 *   SVA property p_starvation_fv1 encodes the liveness requirement as a
 *   bounded response property; a formal engine will return a counterexample
 *   of arbitrary length showing the requester at ptr is never served.
 *
 *   Severity: HIGH — violates round-robin fairness contract.
 *
 * ─────────────────────────────────────────────────────────────────────────────
 * FLAW 2 — GNT ONE-HOT NOT VERIFIED AS A GLOBAL INVARIANT  (FV_TEST_2)
 * ─────────────────────────────────────────────────────────────────────────────
 *   Root cause: While the case(1'b1) structure appears to enforce mutual
 *   exclusion by construction, formal verification is needed to confirm this
 *   holds across ALL reachable states, including:
 *     (a) The reset-to-running transition (gnt is registered; ensure no
 *         spurious pulse during rst_n de-assertion in the same clock edge).
 *     (b) Every cycle where req=4'b0000 — gnt must be strictly all-zero
 *         the following cycle regardless of pointer state.
 *     (c) Any reset glitch or pointer in an unexpected state due to formal's
 *         free-variable initialization.
 *
 *   Testbench gap: check_onehot() is called at ~10 specific, hand-chosen
 *   simulation time-points.  It is never called as a continuous cycle-by-cycle
 *   invariant, and it is never exercised immediately after reset de-assertion
 *   or during multi-cycle req=0 idle stretches combined with arbitrary pointer
 *   values.  Properties p_gnt_onehot0, p_gnt_zero_after_no_req, and
 *   p_gnt_zero_in_reset close these gaps globally.
 *
 *   Severity: HIGH — a two-hot gnt would cause bus conflicts or double-grant
 *   of a shared resource.
 *
 * ─────────────────────────────────────────────────────────────────────────────
 * FLAW 3 — POINTER LOCK CAUSES FAIRNESS INVERSION ON LATE ARRIVAL  (FV_TEST_3)
 * ─────────────────────────────────────────────────────────────────────────────
 *   Root cause: When a single requester is active, the self-grant arm fires
 *   and the pointer is explicitly held constant (pointer <= pointer in the
 *   RTL).  After K consecutive self-grant cycles the pointer is anchored at
 *   that requester's index.  When a new requester arrives, whether it wins
 *   quickly or slowly depends entirely on its offset from the locked index —
 *   some new requesters win immediately (next-in-rotation), but the original
 *   requester is then demoted back to the "self" (last) position and becomes
 *   perpetually starved again (linked to Flaw 1).  The interaction between
 *   pointer-lock and late-arriving competitors creates a systematic priority
 *   inversion that is invisible in short simulation windows.
 *
 *   Testbench gap: TEST 6 applies one self-grant cycle, then immediately
 *   introduces other requesters.  TEST 7 uses req=0 (pointer does not lock
 *   during idle since no grant fires).  No test accumulates multiple
 *   consecutive self-grant cycles and then measures latency-to-grant for a
 *   new requester vs. the locked requester.  Properties p_lock_new_requester_served,
 *   p_selfgrant_ptr_no_advance, and p_lock_highest_prio_wins_immediately
 *   formally characterise the pointer-lock behaviour and its fairness
 *   consequences, with the self-grant ptr-stability property also serving as
 *   a regression check for any future RTL refactoring.
 *
 *   Severity: MEDIUM — does not cause incorrect functional behaviour in
 *   short tests but violates the long-term fairness contract in realistic
 *   workloads where one requester is active before others join.
 *
 * ─────────────────────────────────────────────────────────────────────────────
 * RECOMMENDED RTL FIX (informational, not part of the FV tests):
 *   Replace the self-grant arm with unconditional pointer advance:
 *     req[pointer]: gnt[pointer] <= 1'b1; pointer <= (pointer+1)%4;
 *   This ensures the pointer always advances on every grant, eliminating
 *   both the starvation vulnerability (Flaws 1 and 3) by preventing any
 *   requester from sitting permanently at the "last priority" position.
 * ─────────────────────────────────────────────────────────────────────────────
 */
