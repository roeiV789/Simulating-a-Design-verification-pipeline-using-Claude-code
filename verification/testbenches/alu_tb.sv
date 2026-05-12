// =============================================================================
// File        : alu_tb.sv
// Description : Self-checking testbench for simple_alu (combinational)
// DUT         : simple_alu #(.WIDTH(8))
// =============================================================================

`timescale 1ns/1ps

module simple_alu_tb;

    // -------------------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------------------
    localparam WIDTH = 8;

    // -------------------------------------------------------------------------
    // DUT interface signals
    // -------------------------------------------------------------------------
    logic [WIDTH-1:0] a;
    logic [WIDTH-1:0] b;
    logic [2:0]       op;
    logic [WIDTH-1:0] result;
    logic             zero;
    logic             overflow;

    // -------------------------------------------------------------------------
    // Scoreboard counters
    // -------------------------------------------------------------------------
    int tests_run    = 0;
    int tests_passed = 0;
    int tests_failed = 0;

    // -------------------------------------------------------------------------
    // DUT instantiation
    // -------------------------------------------------------------------------
    simple_alu #(
        .WIDTH(WIDTH)
    ) dut (
        .a        (a),
        .b        (b),
        .op       (op),
        .result   (result),
        .zero     (zero),
        .overflow (overflow)
    );

    // -------------------------------------------------------------------------
    // Task: check_result
    //   Drives inputs, waits for propagation, checks all three outputs.
    //   Parameters:
    //     test_name    - label printed with PASS/FAIL
    //     in_a, in_b   - operand values
    //     in_op        - 3-bit opcode
    //     exp_result   - expected result bus
    //     exp_zero     - expected zero flag
    //     exp_overflow - expected overflow flag
    // -------------------------------------------------------------------------
    task automatic check_result(
        input string          test_name,
        input [WIDTH-1:0]     in_a,
        input [WIDTH-1:0]     in_b,
        input [2:0]           in_op,
        input [WIDTH-1:0]     exp_result,
        input logic           exp_zero,
        input logic           exp_overflow
    );
        logic failed;
        failed = 1'b0;

        // Drive inputs
        a  = in_a;
        b  = in_b;
        op = in_op;

        // Allow combinational logic to settle
        #1;

        tests_run++;

        // Check result
        if (result !== exp_result) begin
            $error("[%0s] result mismatch: expected 0x%02h, got 0x%02h",
                   test_name, exp_result, result);
            failed = 1'b1;
        end

        // Check zero flag
        if (zero !== exp_zero) begin
            $error("[%0s] zero flag mismatch: expected %0b, got %0b",
                   test_name, exp_zero, zero);
            failed = 1'b1;
        end

        // Check overflow flag
        if (overflow !== exp_overflow) begin
            $error("[%0s] overflow flag mismatch: expected %0b, got %0b",
                   test_name, exp_overflow, overflow);
            failed = 1'b1;
        end

        if (failed) begin
            $display("FAIL -- %0s  (a=0x%02h b=0x%02h op=%03b)",
                     test_name, in_a, in_b, in_op);
            tests_failed++;
        end else begin
            $display("PASS -- %0s", test_name);
            tests_passed++;
        end
    endtask

    // -------------------------------------------------------------------------
    // Main stimulus
    // -------------------------------------------------------------------------
    initial begin
        $display("=============================================================");
        $display(" simple_alu Testbench  (WIDTH=%0d)", WIDTH);
        $display("=============================================================");

        // Initialize inputs to known state
        a  = '0;
        b  = '0;
        op = 3'b000;
        #1;

        // -----------------------------------------------------------------
        // ADD (op=000)
        // -----------------------------------------------------------------

        // Test 1: ADD with no overflow: a=5, b=3 -> result=8, overflow=0
        check_result("ADD_no_overflow",
                     8'd5, 8'd3, 3'b000,
                     8'd8, 1'b0, 1'b0);

        // Test 2: ADD overflow: a=255, b=1 -> result=0, overflow=1, zero=1
        check_result("ADD_overflow_wraps_to_zero",
                     8'd255, 8'd1, 3'b000,
                     8'd0, 1'b1, 1'b1);

        // Test 3: ADD boundary: a=MAX(255), b=0 -> result=255, overflow=0
        //         Adding zero to MAX must NOT assert overflow
        check_result("ADD_MAX_plus_zero_no_overflow",
                     8'd255, 8'd0, 3'b000,
                     8'd255, 1'b0, 1'b0);

        // Test 16: ADD producing zero: a=0, b=0 -> result=0, zero=1
        check_result("ADD_zero_plus_zero",
                     8'd0, 8'd0, 3'b000,
                     8'd0, 1'b1, 1'b0);

        // Additional: ADD mid-range with wrap
        //   a=200, b=100 -> 300 mod 256 = 44, overflow=1 (44 < 200)
        check_result("ADD_mid_range_overflow",
                     8'd200, 8'd100, 3'b000,
                     8'd44, 1'b0, 1'b1);

        // -----------------------------------------------------------------
        // SUB (op=001)
        // -----------------------------------------------------------------

        // Test 4: SUB underflow: a=3, b=5 -> result=254, overflow=0
        check_result("SUB_underflow_no_overflow_flag",
                     8'd3, 8'd5, 3'b001,
                     8'd254, 1'b0, 1'b0);

        // Test 5: SUB a==b: result=0, zero=1
        check_result("SUB_equal_operands",
                     8'd7, 8'd7, 3'b001,
                     8'd0, 1'b1, 1'b0);

        // Test 17: SUB wrap: a=0, b=1 -> result=255, overflow must be 0
        check_result("SUB_zero_minus_one_no_overflow",
                     8'd0, 8'd1, 3'b001,
                     8'd255, 1'b0, 1'b0);

        // Additional: normal SUB no wrap
        check_result("SUB_normal",
                     8'd10, 8'd3, 3'b001,
                     8'd7, 1'b0, 1'b0);

        // -----------------------------------------------------------------
        // AND (op=010)
        // -----------------------------------------------------------------

        // Test 6: AND: a=0xFF, b=0x0F -> result=0x0F, zero=0
        check_result("AND_nonzero_result",
                     8'hFF, 8'h0F, 3'b010,
                     8'h0F, 1'b0, 1'b0);

        // Test 7: AND: a=0xAA, b=0x55 -> result=0, zero=1
        check_result("AND_zero_result",
                     8'hAA, 8'h55, 3'b010,
                     8'h00, 1'b1, 1'b0);

        // Additional: AND all ones
        check_result("AND_all_ones",
                     8'hFF, 8'hFF, 3'b010,
                     8'hFF, 1'b0, 1'b0);

        // -----------------------------------------------------------------
        // OR (op=011)
        // -----------------------------------------------------------------

        // Test 8: OR: a=0xAA, b=0x55 -> result=0xFF
        check_result("OR_complementary",
                     8'hAA, 8'h55, 3'b011,
                     8'hFF, 1'b0, 1'b0);

        // Additional: OR producing zero (both zero)
        check_result("OR_zero_operands",
                     8'h00, 8'h00, 3'b011,
                     8'h00, 1'b1, 1'b0);

        // Additional: OR with self
        check_result("OR_with_self",
                     8'hA3, 8'hA3, 3'b011,
                     8'hA3, 1'b0, 1'b0);

        // -----------------------------------------------------------------
        // XOR (op=100)
        // -----------------------------------------------------------------

        // Test 9: XOR: a=0xFF, b=0xFF -> result=0, zero=1
        check_result("XOR_same_operands_zero",
                     8'hFF, 8'hFF, 3'b100,
                     8'h00, 1'b1, 1'b0);

        // Additional: XOR produces non-zero
        check_result("XOR_nonzero_result",
                     8'hAA, 8'h55, 3'b100,
                     8'hFF, 1'b0, 1'b0);

        // Additional: XOR with zero operand is identity
        check_result("XOR_with_zero",
                     8'hC3, 8'h00, 3'b100,
                     8'hC3, 1'b0, 1'b0);

        // -----------------------------------------------------------------
        // SLT (op=101) — result = (a < b) ? 1 : 0, zero-extended to WIDTH
        // -----------------------------------------------------------------

        // Test 10: SLT a<b -> result=1, zero=0
        check_result("SLT_a_less_than_b",
                     8'd3, 8'd7, 3'b101,
                     8'd1, 1'b0, 1'b0);

        // Test 11: SLT a>b -> result=0, zero=1
        check_result("SLT_a_greater_than_b",
                     8'd10, 8'd2, 3'b101,
                     8'd0, 1'b1, 1'b0);

        // Test 12: SLT a==b -> result=0, zero=1 (equal is NOT less-than)
        check_result("SLT_a_equal_b",
                     8'd5, 8'd5, 3'b101,
                     8'd0, 1'b1, 1'b0);

        // Test 13: SLT upper bits zero-extended: result[WIDTH-1:1] must be 0
        //   Use a=0, b=1 so result=1 (only bit 0 set)
        a  = 8'd0;
        b  = 8'd1;
        op = 3'b101;
        #1;
        begin : SLT_UPPER_BITS_CHECK
            logic failed_local;
            failed_local = 1'b0;
            tests_run++;
            if (result[WIDTH-1:1] !== {(WIDTH-1){1'b0}}) begin
                $error("[SLT_upper_bits_zero_extended] result[%0d:1] = 0x%0h, expected 0",
                       WIDTH-1, result[WIDTH-1:1]);
                failed_local = 1'b1;
            end
            if (result[0] !== 1'b1) begin
                $error("[SLT_upper_bits_zero_extended] result[0] = %0b, expected 1", result[0]);
                failed_local = 1'b1;
            end
            if (failed_local) begin
                $display("FAIL -- SLT_upper_bits_zero_extended");
                tests_failed++;
            end else begin
                $display("PASS -- SLT_upper_bits_zero_extended");
                tests_passed++;
            end
        end

        // Additional: SLT boundary — a=0, b=255 (min vs max)
        check_result("SLT_min_vs_max",
                     8'd0, 8'd255, 3'b101,
                     8'd1, 1'b0, 1'b0);

        // Additional: SLT boundary — a=255, b=0 (max vs min)
        check_result("SLT_max_vs_min",
                     8'd255, 8'd0, 3'b101,
                     8'd0, 1'b1, 1'b0);

        // -----------------------------------------------------------------
        // Undefined opcodes (op=110, op=111)
        // Result must be 0, zero must be asserted, overflow must be 0
        // -----------------------------------------------------------------

        // Test 14: Undefined op=6
        check_result("UNDEF_op6",
                     8'hAB, 8'hCD, 3'b110,
                     8'h00, 1'b1, 1'b0);

        // Test 15: Undefined op=7
        check_result("UNDEF_op7",
                     8'hAB, 8'hCD, 3'b111,
                     8'h00, 1'b1, 1'b0);

        // -----------------------------------------------------------------
        // Summary
        // -----------------------------------------------------------------
        $display("=============================================================");
        $display(" TEST SUMMARY");
        $display("   Total run    : %0d", tests_run);
        $display("   Total passed : %0d", tests_passed);
        $display("   Total failed : %0d", tests_failed);
        if (tests_failed == 0)
            $display(" ALL TESTS PASSED");
        else
            $display(" %0d TEST(S) FAILED", tests_failed);
        $display("=============================================================");

        $finish;
    end

endmodule
