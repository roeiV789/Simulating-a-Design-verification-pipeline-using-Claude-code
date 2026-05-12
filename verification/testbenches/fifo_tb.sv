// ============================================================================
// File        : fifo_tb.sv
// Description : Self-checking UVM-style testbench for synchronous_fifo
//               Tests all functional requirements and edge cases.
// ============================================================================

`timescale 1ns/1ps

module synchronous_fifo_tb;

    // -------------------------------------------------------------------------
    // Parameters — must match DUT defaults
    // -------------------------------------------------------------------------
    localparam DATA_WIDTH = 8;
    localparam DEPTH      = 16;
    localparam THRESHOLD  = 12;
    localparam CLK_PERIOD = 10; // ns

    // -------------------------------------------------------------------------
    // DUT port signals
    // -------------------------------------------------------------------------
    logic                       clk;
    logic                       rst_n;
    logic [DATA_WIDTH-1:0]      w_data;
    logic                       w_en;
    logic                       full;
    logic                       almost_full;
    logic [DATA_WIDTH-1:0]      r_data;
    logic                       r_en;
    logic                       empty;
    logic [$clog2(DEPTH):0]     count;

    // -------------------------------------------------------------------------
    // DUT instantiation
    // -------------------------------------------------------------------------
    synchronous_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .THRESHOLD  (THRESHOLD)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .w_data      (w_data),
        .w_en        (w_en),
        .full        (full),
        .almost_full (almost_full),
        .r_data      (r_data),
        .r_en        (r_en),
        .empty       (empty),
        .count       (count)
    );

    // -------------------------------------------------------------------------
    // Clock generation — 10 ns period, posedge every 5 ns
    // -------------------------------------------------------------------------
    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // -------------------------------------------------------------------------
    // Test accounting
    // -------------------------------------------------------------------------
    int tests_run    = 0;
    int tests_passed = 0;
    int tests_failed = 0;

    // -------------------------------------------------------------------------
    // Helper: check a condition, print PASS/FAIL
    // -------------------------------------------------------------------------
    task automatic check(
        input string   test_name,
        input logic    condition
    );
        tests_run++;
        if (condition) begin
            $display("[PASS] %s", test_name);
            tests_passed++;
        end else begin
            $error("[FAIL] %s", test_name);
            tests_failed++;
        end
    endtask

    // -------------------------------------------------------------------------
    // Helper: apply reset
    // -------------------------------------------------------------------------
    task automatic apply_reset();
        rst_n  = 0;
        w_en   = 0;
        r_en   = 0;
        w_data = '0;
        @(posedge clk); #1;  // hold reset for one cycle
        @(posedge clk); #1;
        rst_n  = 1;
        @(posedge clk); #1;  // one idle cycle after de-reset
    endtask

    // -------------------------------------------------------------------------
    // Helper: drive one write beat (does NOT wait for next clock)
    //         Caller must @(posedge clk) to advance the cycle.
    // -------------------------------------------------------------------------
    task automatic drive_write(input logic [DATA_WIDTH-1:0] data);
        w_data = data;
        w_en   = 1;
    endtask

    // -------------------------------------------------------------------------
    // Helper: drive one read beat
    // -------------------------------------------------------------------------
    task automatic drive_read();
        r_en = 1;
    endtask

    // -------------------------------------------------------------------------
    // Helper: idle signals
    // -------------------------------------------------------------------------
    task automatic idle();
        w_en   = 0;
        r_en   = 0;
        w_data = '0;
    endtask

    // -------------------------------------------------------------------------
    // Helper: fill FIFO with N entries starting from base value
    //         Returns array of written values via output.
    //         Leaves w_en=0 after completion.
    // -------------------------------------------------------------------------
    task automatic fill_n(
        input  int                    n,
        input  logic [DATA_WIDTH-1:0] base,
        output logic [DATA_WIDTH-1:0] written[$]
    );
        written = {};
        for (int i = 0; i < n; i++) begin
            @(posedge clk); #1;
            if (!full) begin
                w_data = base + i[DATA_WIDTH-1:0];
                w_en   = 1;
                written.push_back(w_data);
            end else begin
                w_en = 0;
            end
        end
        @(posedge clk); #1;
        w_en = 0;
    endtask

    // =========================================================================
    // Main test sequence
    // =========================================================================
    initial begin
        // Simulation timeout guard
        fork
            begin
                #100_000;
                $display("TIMEOUT — simulation exceeded 100 us");
                $finish;
            end
        join_none

        // Initialise all inputs before reset
        rst_n  = 0;
        w_en   = 0;
        r_en   = 0;
        w_data = '0;

        // =====================================================================
        // TEST 1 — Active-low reset clears w_ptr, r_ptr, count to 0
        // =====================================================================
        $display("\n--- TEST 1: Reset clears count, asserts empty, deasserts full ---");
        @(posedge clk); #1;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;
        check("T1.a: count==0 after reset",      count      == 0);
        check("T1.b: empty==1 after reset",       empty      == 1'b1);
        check("T1.c: full==0 after reset",        full       == 1'b0);
        check("T1.d: almost_full==0 after reset", almost_full == 1'b0);

        // =====================================================================
        // TEST 2 — Basic write then read (registered read latency = 1 cycle)
        // =====================================================================
        $display("\n--- TEST 2: Basic write / read with 1-cycle r_data latency ---");
        apply_reset();

        // Write 0xAB
        @(posedge clk); #1;
        w_data = 8'hAB;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        check("T2.a: count==1 after one write", count == 1);
        check("T2.b: empty==0 after one write", empty == 1'b0);

        // Assert r_en; data appears ONE cycle later
        r_en = 1;
        @(posedge clk); #1;  // r_data registered here
        r_en = 0;
        check("T2.c: r_data==0xAB one cycle after r_en", r_data == 8'hAB);
        check("T2.d: count==0 after read",               count  == 0);
        check("T2.e: empty==1 after draining",            empty  == 1'b1);

        // =====================================================================
        // TEST 3 — Write-while-full: w_ptr and count must NOT change
        // =====================================================================
        $display("\n--- TEST 3: Write-while-full is silently dropped ---");
        apply_reset();

        // Fill FIFO completely
        for (int i = 0; i < DEPTH; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T3.a: full==1 after DEPTH writes",  full  == 1'b1);
        check("T3.b: count==DEPTH after filling",  count == DEPTH);

        // Attempt one more write while full
        @(posedge clk); #1;
        w_data = 8'hFF;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        check("T3.c: count unchanged after write-while-full", count == DEPTH);
        check("T3.d: full still asserted",                    full  == 1'b1);

        // =====================================================================
        // TEST 4 — Read-while-empty: r_ptr, r_data, count must NOT change
        // =====================================================================
        $display("\n--- TEST 4: Read-while-empty is silently dropped ---");
        apply_reset();

        // Capture r_data before the spurious read
        logic [DATA_WIDTH-1:0] rdata_before;
        rdata_before = r_data;

        r_en = 1;
        @(posedge clk); #1;
        r_en = 0;
        check("T4.a: count unchanged on read-while-empty",  count  == 0);
        check("T4.b: empty still asserted",                 empty  == 1'b1);
        check("T4.c: r_data unchanged on read-while-empty", r_data == rdata_before);

        // =====================================================================
        // TEST 5 — Simultaneous read+write: count unchanged, both ptrs advance
        // =====================================================================
        $display("\n--- TEST 5: Simultaneous read+write ---");
        apply_reset();

        // Pre-load one entry (count will be 1)
        @(posedge clk); #1;
        w_data = 8'hC0;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        check("T5.a: count==1 before simultaneous op", count == 1);

        // Simultaneous read+write
        @(posedge clk); #1;
        w_data = 8'hC1;
        w_en   = 1;
        r_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        r_en = 0;
        // count should remain 1 (one written, one read)
        check("T5.b: count==1 after sim read+write",       count  == 1);
        // r_data reflects the value that was in the FIFO (0xC0)
        check("T5.c: r_data==0xC0 (pre-loaded value)",     r_data == 8'hC0);

        // =====================================================================
        // TEST 6 — Simultaneous read+write at count=1 (edge)
        // =====================================================================
        $display("\n--- TEST 6: Simultaneous read+write at count==1 ---");
        apply_reset();

        @(posedge clk); #1;
        w_data = 8'hD0;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;

        @(posedge clk); #1;
        w_data = 8'hD1;
        w_en   = 1;
        r_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        r_en = 0;
        check("T6.a: count==1 after sim rw at count=1",    count  == 1);
        check("T6.b: r_data==0xD0",                        r_data == 8'hD0);
        check("T6.c: FIFO not empty",                      empty  == 1'b0);
        check("T6.d: FIFO not full",                       full   == 1'b0);

        // =====================================================================
        // TEST 7 — Simultaneous read+write at count=DEPTH-1
        // =====================================================================
        $display("\n--- TEST 7: Simultaneous read+write at count==DEPTH-1 ---");
        apply_reset();

        // Fill to DEPTH-1
        for (int i = 0; i < DEPTH-1; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i + 8'hE0);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T7.a: count==DEPTH-1 before sim rw", count == DEPTH-1);

        @(posedge clk); #1;
        w_data = 8'hEF;
        w_en   = 1;
        r_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        r_en = 0;
        // count stays at DEPTH-1
        check("T7.b: count==DEPTH-1 after sim rw",  count == DEPTH-1);
        check("T7.c: FIFO not full after sim rw",   full  == 1'b0);

        // =====================================================================
        // TEST 8 — almost_full assertion: count reaches THRESHOLD
        // =====================================================================
        $display("\n--- TEST 8: almost_full asserts when count >= THRESHOLD ---");
        apply_reset();

        // Write THRESHOLD-1 entries
        for (int i = 0; i < THRESHOLD-1; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T8.a: almost_full==0 at count==THRESHOLD-1", almost_full == 1'b0);
        check("T8.b: count==THRESHOLD-1",                   count == THRESHOLD-1);

        // One more write to reach THRESHOLD
        @(posedge clk); #1;
        w_data = 8'hAA;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        check("T8.c: almost_full==1 at count==THRESHOLD",   almost_full == 1'b1);
        check("T8.d: count==THRESHOLD",                     count == THRESHOLD);

        // =====================================================================
        // TEST 9 — almost_full deassertion: one read from count=THRESHOLD
        // =====================================================================
        $display("\n--- TEST 9: almost_full deasserts after read from THRESHOLD ---");
        // FIFO still at THRESHOLD from test 8

        r_en = 1;
        @(posedge clk); #1;
        r_en = 0;
        check("T9.a: count==THRESHOLD-1 after read",        count       == THRESHOLD-1);
        check("T9.b: almost_full deasserted",               almost_full == 1'b0);

        // =====================================================================
        // TEST 10 — Fill completely then drain completely; verify FIFO order
        // =====================================================================
        $display("\n--- TEST 10: Fill then drain — verify FIFO ordering ---");
        apply_reset();

        // Write DEPTH unique values
        for (int i = 0; i < DEPTH; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i + 8'h10);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T10.a: full after DEPTH writes",    full  == 1'b1);
        check("T10.b: count==DEPTH",               count == DEPTH);

        // Drain and check order
        begin
            logic [DATA_WIDTH-1:0] expected;
            logic order_ok;
            order_ok = 1'b1;
            for (int i = 0; i < DEPTH; i++) begin
                expected = 8'(i + 8'h10);
                r_en = 1;
                @(posedge clk); #1;  // r_data registered
                r_en = 0;
                if (r_data !== expected) begin
                    $error("[FAIL] T10 FIFO order mismatch at slot %0d: expected 0x%02h, got 0x%02h",
                           i, expected, r_data);
                    order_ok = 1'b0;
                end
                @(posedge clk); #1;
            end
            check("T10.c: FIFO ordering preserved across full fill+drain", order_ok == 1'b1);
        end
        check("T10.d: empty after full drain", empty == 1'b1);

        // =====================================================================
        // TEST 11 — Reset mid-operation: assert rst_n during a write
        // =====================================================================
        $display("\n--- TEST 11: Reset mid-operation recovery ---");
        apply_reset();

        // Start a write
        @(posedge clk); #1;
        w_data = 8'h55;
        w_en   = 1;
        // Assert reset in the middle (between clock edges)
        #2;
        rst_n = 0;
        @(posedge clk); #1;
        w_en  = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        check("T11.a: count==0 after mid-write reset",   count == 0);
        check("T11.b: empty==1 after mid-write reset",   empty == 1'b1);
        check("T11.c: full==0 after mid-write reset",    full  == 1'b0);

        // Verify FIFO is operational after reset
        @(posedge clk); #1;
        w_data = 8'h5A;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        check("T11.d: can write after recovery",         count == 1);
        r_en = 1;
        @(posedge clk); #1;
        r_en = 0;
        check("T11.e: can read back correct value",      r_data == 8'h5A);

        // =====================================================================
        // TEST 12 — Reset with data in FIFO: pointers reset to 0
        // =====================================================================
        $display("\n--- TEST 12: Reset with data in FIFO ---");
        apply_reset();

        // Write a few entries
        for (int i = 0; i < 5; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i + 8'h20);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T12.a: count==5 before reset", count == 5);

        // Apply reset
        @(posedge clk); #1;
        rst_n = 0;
        @(posedge clk); #1;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        check("T12.b: count==0 after reset with data", count == 0);
        check("T12.c: empty==1 after reset",           empty == 1'b1);
        check("T12.d: full==0 after reset",            full  == 1'b0);

        // Write from scratch — should see first value at first read
        @(posedge clk); #1;
        w_data = 8'hBB;
        w_en   = 1;
        @(posedge clk); #1;
        w_en = 0;
        r_en = 1;
        @(posedge clk); #1;
        r_en = 0;
        check("T12.e: first read after re-init is correct", r_data == 8'hBB);

        // =====================================================================
        // TEST 13 — Back-to-back burst writes then burst reads
        // =====================================================================
        $display("\n--- TEST 13: Burst write then burst read ---");
        apply_reset();

        localparam BURST = 8;
        logic [DATA_WIDTH-1:0] burst_data [BURST];

        // Burst write
        for (int i = 0; i < BURST; i++) begin
            burst_data[i] = 8'(8'h30 + i);
            @(posedge clk); #1;
            w_data = burst_data[i];
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T13.a: count==BURST after burst write", count == BURST);

        // Burst read and verify
        begin
            logic burst_ok;
            burst_ok = 1'b1;
            for (int i = 0; i < BURST; i++) begin
                r_en = 1;
                @(posedge clk); #1;  // data registered
                r_en = 0;
                if (r_data !== burst_data[i]) begin
                    $error("[FAIL] T13 burst read mismatch at %0d: expected 0x%02h, got 0x%02h",
                           i, burst_data[i], r_data);
                    burst_ok = 1'b0;
                end
                @(posedge clk); #1;
            end
            check("T13.b: burst read data matches write order", burst_ok == 1'b1);
        end
        check("T13.c: empty after burst drain", empty == 1'b1);

        // =====================================================================
        // TEST 14 — Pointer wrap-around across DEPTH boundary
        // =====================================================================
        $display("\n--- TEST 14: Pointer wrap-around ---");
        apply_reset();

        // Fill half, drain half, fill again to force wrap
        for (int i = 0; i < DEPTH/2; i++) begin
            @(posedge clk); #1;
            w_data = 8'(i);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;

        // Drain the half
        for (int i = 0; i < DEPTH/2; i++) begin
            r_en = 1;
            @(posedge clk); #1;
            r_en = 0;
            @(posedge clk); #1;
        end
        check("T14.a: empty after draining first half", empty == 1'b1);

        // Fill again (w_ptr has wrapped)
        for (int i = 0; i < DEPTH; i++) begin
            @(posedge clk); #1;
            w_data = 8'(8'h40 + i);
            w_en   = 1;
        end
        @(posedge clk); #1;
        w_en = 0;
        check("T14.b: full after second fill (wrap)",   full  == 1'b1);
        check("T14.c: count==DEPTH",                    count == DEPTH);

        // Verify data integrity after wrap
        begin
            logic wrap_ok;
            wrap_ok = 1'b1;
            for (int i = 0; i < DEPTH; i++) begin
                logic [DATA_WIDTH-1:0] exp;
                exp  = 8'(8'h40 + i);
                r_en = 1;
                @(posedge clk); #1;
                r_en = 0;
                if (r_data !== exp) begin
                    $error("[FAIL] T14 wrap read mismatch at %0d: expected 0x%02h, got 0x%02h",
                           i, exp, r_data);
                    wrap_ok = 1'b0;
                end
                @(posedge clk); #1;
            end
            check("T14.d: data correct across pointer wrap", wrap_ok == 1'b1);
        end

        // =====================================================================
        // SUMMARY
        // =====================================================================
        $display("\n============================================================");
        $display("  TESTBENCH SUMMARY");
        $display("  Total tests run    : %0d", tests_run);
        $display("  Total tests passed : %0d", tests_passed);
        $display("  Total tests failed : %0d", tests_failed);
        if (tests_failed == 0)
            $display("  OVERALL RESULT     : PASS");
        else
            $display("  OVERALL RESULT     : FAIL");
        $display("============================================================\n");

        $finish;
    end

endmodule
