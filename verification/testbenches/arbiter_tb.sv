// =============================================================================
// rr_arbiter_tb.sv
// Self-checking testbench for the 4-requester round-robin arbiter.
// Clock period : 10 ns
// Reset        : active-low, asynchronous
// DUT latency  : gnt is REGISTERED — one cycle after req is sampled
// =============================================================================
`timescale 1ns/1ps

module rr_arbiter_tb;

    // -------------------------------------------------------------------------
    // DUT signals
    // -------------------------------------------------------------------------
    logic       clk;
    logic       rst_n;
    logic [3:0] req;
    logic [3:0] gnt;

    // -------------------------------------------------------------------------
    // Scoreboard counters
    // -------------------------------------------------------------------------
    integer tests_run    = 0;
    integer tests_passed = 0;
    integer tests_failed = 0;

    // -------------------------------------------------------------------------
    // DUT instantiation
    // -------------------------------------------------------------------------
    rr_arbiter dut (
        .clk   (clk),
        .rst_n (rst_n),
        .req   (req),
        .gnt   (gnt)
    );

    // -------------------------------------------------------------------------
    // Clock generation — 10 ns period
    // -------------------------------------------------------------------------
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // Simulation timeout guard
    // -------------------------------------------------------------------------
    initial begin
        #10_000;
        $display("TIMEOUT: simulation exceeded 10 us — forcing finish");
        $finish;
    end

    // -------------------------------------------------------------------------
    // Helper tasks
    // -------------------------------------------------------------------------

    // Apply reset for 3 full clock cycles then release
    task automatic apply_reset();
        rst_n = 1'b0;
        req   = 4'b0000;
        @(negedge clk);
        @(negedge clk);
        @(negedge clk);
        @(negedge clk);
        rst_n = 1'b1;
    endtask

    // Drive req for one cycle, then clock once so the registered gnt settles.
    // After the task returns we are at the rising edge where gnt is valid.
    task automatic drive_and_clock(input logic [3:0] r);
        req = r;
        @(posedge clk);   // req sampled here → gnt will appear next posedge
        #1;               // small delta so gnt is stable before we check
    endtask

    // Check gnt equals expected value; print PASS/FAIL and update counters.
    task automatic check_gnt(
        input logic [3:0] expected,
        input string       test_name
    );
        tests_run++;
        if (gnt === expected) begin
            $display("PASS : %s | req=%04b gnt=%04b (expected %04b)",
                     test_name, req, gnt, expected);
            tests_passed++;
        end else begin
            $error("FAIL : %s | req=%04b gnt=%04b (expected %04b)",
                   test_name, req, gnt, expected);
            tests_failed++;
        end
    endtask

    // Verify at most one gnt bit asserted (one-hot or all-zero).
    task automatic check_onehot(input string test_name);
        tests_run++;
        if ($onehot0(gnt)) begin
            $display("PASS : %s [one-hot check] gnt=%04b", test_name, gnt);
            tests_passed++;
        end else begin
            $error("FAIL : %s [one-hot check] gnt=%04b — multiple bits set",
                   test_name, gnt);
            tests_failed++;
        end
    endtask

    // -------------------------------------------------------------------------
    // Main test sequence
    // -------------------------------------------------------------------------
    initial begin
        $display("=== rr_arbiter testbench start ===");

        // Initialise driven signals before any clock edge
        rst_n = 1'b0;
        req   = 4'b0000;

        // =====================================================================
        // TEST 1 — Asynchronous reset: gnt must be 0 while rst_n is low
        // =====================================================================
        $display("--- TEST 1: Asynchronous reset ---");
        rst_n = 1'b0;
        req   = 4'b1111;          // drive requests while in reset
        #3;                        // wait without a clock edge
        tests_run++;
        if (gnt === 4'b0000) begin
            $display("PASS : TEST1_ASYNC_RESET | gnt=%04b during rst_n=0 (no clock edge needed)", gnt);
            tests_passed++;
        end else begin
            $error("FAIL : TEST1_ASYNC_RESET | gnt=%04b — expected 4'b0000 during reset", gnt);
            tests_failed++;
        end

        // Release reset cleanly at negedge, then wait a cycle
        @(negedge clk); rst_n = 1'b1; req = 4'b0000;
        @(posedge clk); #1;
        check_gnt(4'b0000, "TEST1_POST_RESET_GNT_CLEAR");

        // =====================================================================
        // TEST 2 — Single request req[0], pointer starts at 0 after reset
        // DUT priority when ptr=0: req[1]>req[2]>req[3]>req[0].
        // Only req[0] active → req[0] wins (self-grant). gnt[0]=1.
        // =====================================================================
        $display("--- TEST 2: Single request req[0] ---");
        apply_reset();
        // After reset pointer=0. Drive req[0] and clock once.
        drive_and_clock(4'b0001);
        check_gnt(4'b0001, "TEST2_SINGLE_REQ0");
        check_onehot("TEST2_SINGLE_REQ0");

        // =====================================================================
        // TEST 3 — Single request req[2]
        // After reset pointer=0. Priority: req[1]>req[2]>req[3]>req[0].
        // Only req[2] active → gnt[2]=1, pointer moves to 2.
        // =====================================================================
        $display("--- TEST 3: Single request req[2] after fresh reset ---");
        apply_reset();
        drive_and_clock(4'b0100);
        check_gnt(4'b0100, "TEST3_SINGLE_REQ2");
        check_onehot("TEST3_SINGLE_REQ2");

        // =====================================================================
        // TEST 4 — Round-robin fairness: all 4 requesters active simultaneously
        // Starting from pointer=0 after reset the expected grant sequence is:
        //   cycle 1 → gnt[1] (ptr moves to 1)
        //   cycle 2 → gnt[2] (ptr moves to 2)
        //   cycle 3 → gnt[3] (ptr moves to 3)
        //   cycle 4 → gnt[0] (ptr moves to 0)
        // =====================================================================
        $display("--- TEST 4: Round-robin fairness, all req asserted ---");
        apply_reset();

        req = 4'b1111;
        @(posedge clk); #1;
        check_gnt(4'b0010, "TEST4_RR_CYCLE1_GNT1");
        check_onehot("TEST4_RR_CYCLE1");

        // keep req asserted; just clock again
        @(posedge clk); #1;
        check_gnt(4'b0100, "TEST4_RR_CYCLE2_GNT2");
        check_onehot("TEST4_RR_CYCLE2");

        @(posedge clk); #1;
        check_gnt(4'b1000, "TEST4_RR_CYCLE3_GNT3");
        check_onehot("TEST4_RR_CYCLE3");

        @(posedge clk); #1;
        check_gnt(4'b0001, "TEST4_RR_CYCLE4_GNT0");
        check_onehot("TEST4_RR_CYCLE4");

        req = 4'b0000;

        // =====================================================================
        // TEST 5 — After pointer=1, simultaneous req[0,2,3] — winner = req[2]
        // Advance pointer to 1: grant req[1] once from ptr=0.
        // Then drive req[0,2,3]. Priority from ptr=1: req[2]>req[3]>req[0]>req[1].
        // =====================================================================
        $display("--- TEST 5: ptr=1, simultaneous req[0,2,3] → gnt[2] ---");
        apply_reset();

        // Step 1: advance pointer to 1 by granting req[1]
        drive_and_clock(4'b0010);   // gnt[1], ptr→1
        check_gnt(4'b0010, "TEST5_SETUP_ADVANCE_PTR");

        // Step 2: now ptr=1; drive req[0,2,3]
        drive_and_clock(4'b1101);
        check_gnt(4'b0100, "TEST5_PTR1_REQ023_WIN_REQ2");
        check_onehot("TEST5_PTR1_REQ023");

        // =====================================================================
        // TEST 6 — Self-grant: only req[ptr] active, pointer does NOT advance
        // Advance pointer to 2, then assert only req[2].
        // req[2] wins; pointer should stay at 2 (self-grant rule).
        // Verify by checking that next time req[0,1,3] are all asserted,
        // the winner is req[3] (ptr+1 from 2), not req[0] or req[1].
        // =====================================================================
        $display("--- TEST 6: Self-grant, pointer stays unchanged ---");
        apply_reset();

        // Advance ptr to 2: grant req[1] (ptr→1), then req[2] (ptr→2)
        drive_and_clock(4'b0010);   // ptr→1
        drive_and_clock(4'b0100);   // ptr→2
        check_gnt(4'b0100, "TEST6_SETUP_PTR2");

        // Self-grant: only req[2] active; ptr stays at 2
        drive_and_clock(4'b0100);
        check_gnt(4'b0100, "TEST6_SELFGRANT_GNT2");

        // Now ptr is still 2. Drive req[0,1,3]: winner must be req[3] (ptr+1).
        drive_and_clock(4'b1011);
        check_gnt(4'b1000, "TEST6_AFTER_SELFGRANT_PTR_UNCHANGED");
        check_onehot("TEST6_AFTER_SELFGRANT");

        // =====================================================================
        // TEST 7 — No request for multiple cycles: gnt stays 0, ptr unchanged
        // =====================================================================
        $display("--- TEST 7: No request, gnt stays 0 ---");
        apply_reset();

        // Advance ptr to 1 so we have a known non-zero baseline pointer
        drive_and_clock(4'b0010);   // ptr→1

        // De-assert all requests for 4 cycles
        req = 4'b0000;
        repeat (4) begin
            @(posedge clk); #1;
            check_gnt(4'b0000, "TEST7_NO_REQ_GNT_STAYS_0");
        end

        // Verify pointer is still 1: req[0,2,3] should grant req[2] (ptr+1 from 1)
        drive_and_clock(4'b1101);
        check_gnt(4'b0100, "TEST7_PTR_UNCHANGED_AFTER_NO_REQ");

        // =====================================================================
        // TEST 8 — req deasserts before grant arrives: gnt must NOT fire
        // Drive req[3] for exactly ONE half-cycle (deassert before posedge)
        // then verify gnt[3] does not appear.
        // =====================================================================
        $display("--- TEST 8: req deasserts before clk edge, no spurious gnt ---");
        apply_reset();

        // Assert req[3] just after a negedge, then deassert before the next posedge
        @(negedge clk);
        req = 4'b1000;   // assert
        #2;              // hold briefly (less than half a 10 ns period)
        req = 4'b0000;   // deassert before posedge
        @(posedge clk); #1;
        check_gnt(4'b0000, "TEST8_REQ_DROPPED_BEFORE_CLK_NO_GNT");

        // =====================================================================
        // TEST 9 — Requester holds req after being granted: lowest priority next
        // req[1] gets granted (ptr→1). Keep req[1] asserted and add req[2,3].
        // Priority from ptr=1: req[2]>req[3]>req[0]>req[1], so gnt[2].
        // =====================================================================
        $display("--- TEST 9: Requester holds req after grant, gets lowest priority ---");
        apply_reset();

        // Grant req[1] to set ptr=1
        drive_and_clock(4'b0010);
        check_gnt(4'b0010, "TEST9_SETUP_GNT1");

        // Keep req[1] plus assert req[2,3]
        drive_and_clock(4'b1110);
        check_gnt(4'b0100, "TEST9_HOLD_REQ1_GNT2");
        check_onehot("TEST9_HOLD_REQ1");

        // =====================================================================
        // TEST 10 — Pointer wrap-around: advance ptr to 3, next priority is req[0]
        // =====================================================================
        $display("--- TEST 10: Pointer wrap-around, ptr=3 → next winner is req[0] ---");
        apply_reset();

        // Advance pointer to 3: grant req[1]→ptr=1, req[2]→ptr=2, req[3]→ptr=3
        drive_and_clock(4'b0010);   // ptr→1
        drive_and_clock(4'b0100);   // ptr→2
        drive_and_clock(4'b1000);   // ptr→3
        check_gnt(4'b1000, "TEST10_SETUP_PTR3");

        // Now ptr=3; drive req[0,1,2] — priority: req[0]>req[1]>req[2]>req[3]
        drive_and_clock(4'b0111);
        check_gnt(4'b0001, "TEST10_WRAPAROUND_GNT0");
        check_onehot("TEST10_WRAPAROUND");

        // =====================================================================
        // TEST 11 — Reset during active arbitration clears gnt immediately
        // =====================================================================
        $display("--- TEST 11: Reset during active arbitration ---");
        // Drive requests and let one grant happen
        apply_reset();
        req = 4'b1111;
        @(posedge clk); #1;
        // gnt should be non-zero (req[1] from ptr=0)
        check_gnt(4'b0010, "TEST11_PRE_RESET_GNT_ACTIVE");

        // Assert reset asynchronously mid-cycle (between clock edges)
        #2;
        rst_n = 1'b0;   // asynchronous assertion — gnt must clear without a clock
        #1;
        tests_run++;
        if (gnt === 4'b0000) begin
            $display("PASS : TEST11_ASYNC_RESET_CLEARS_GNT | gnt=%04b immediately after rst_n=0", gnt);
            tests_passed++;
        end else begin
            $error("FAIL : TEST11_ASYNC_RESET_CLEARS_GNT | gnt=%04b — expected 4'b0000", gnt);
            tests_failed++;
        end

        // Release reset
        @(negedge clk); rst_n = 1'b1; req = 4'b0000;
        @(posedge clk); #1;

        // =====================================================================
        // TEST 12 — Sequential single-requester grants: req[0]→req[1]→req[2]→req[3]
        // =====================================================================
        $display("--- TEST 12: Sequential single-requester grants ---");
        apply_reset();

        // req[0]: self-grant from ptr=0, ptr stays 0
        drive_and_clock(4'b0001);
        check_gnt(4'b0001, "TEST12_SEQ_GNT0");
        check_onehot("TEST12_SEQ_GNT0");

        // req[1]: from ptr=0, req[1] is highest (ptr+1), ptr→1
        drive_and_clock(4'b0010);
        check_gnt(4'b0010, "TEST12_SEQ_GNT1");
        check_onehot("TEST12_SEQ_GNT1");

        // req[2]: from ptr=1, req[2] is highest (ptr+1), ptr→2
        drive_and_clock(4'b0100);
        check_gnt(4'b0100, "TEST12_SEQ_GNT2");
        check_onehot("TEST12_SEQ_GNT2");

        // req[3]: from ptr=2, req[3] is highest (ptr+1), ptr→3
        drive_and_clock(4'b1000);
        check_gnt(4'b1000, "TEST12_SEQ_GNT3");
        check_onehot("TEST12_SEQ_GNT3");

        // =====================================================================
        // Summary
        // =====================================================================
        $display("=================================================");
        $display("=== SIMULATION COMPLETE                       ===");
        $display("=================================================");
        $display("  Total tests run    : %0d", tests_run);
        $display("  Tests PASSED       : %0d", tests_passed);
        $display("  Tests FAILED       : %0d", tests_failed);
        $display("=================================================");

        if (tests_failed == 0)
            $display("ALL TESTS PASSED");
        else
            $display("SOME TESTS FAILED — see $error messages above");

        $finish;
    end

endmodule
