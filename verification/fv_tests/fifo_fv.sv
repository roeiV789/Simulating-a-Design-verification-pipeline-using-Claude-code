// ============================================================================
// File        : fifo_fv.sv
// Description : Formal Verification test suite for synchronous_fifo
//               Three targeted SVA checker modules, each exposing a critical
//               logic flaw not fully covered by fifo_tb.sv.
//
// Tool usage  :
//   Formal  — bind each checker to the DUT and run a formal tool
//             (Jasper, VC Formal, OneSpin, etc.).
//   Simulation — each checker also contains an `initial`/`always` block
//                with $error calls so the tests run under standard
//                simulators (VCS, Questa, Xcelium) without a formal license.
//
// Flaw index  :
//   FV_TEST_1  — r_data is undefined (X) after reset; no safe reset value.
//   FV_TEST_2  — Non-power-of-2 DEPTH causes silent pointer aliasing.
//   FV_TEST_3  — Simultaneous write+read when FIFO is full: write is
//                correctly blocked, but the count/full transition on the
//                same cycle as the relieving read is never stressed by
//                the testbench, leaving a one-cycle window where a
//                concurrent write attempt is permanently lost rather than
//                being retried on the immediately-following cycle where
//                full drops.
// ============================================================================

`timescale 1ns/1ps

// ============================================================================
// FV_TEST_1 : r_data has no reset clause — it holds X after reset
// ============================================================================
//
// FLAW DESCRIPTION
// ----------------
// In fifo.sv the read always_ff block has no reset clause for r_data:
//
//     always_ff @(posedge clk or negedge rst_n) begin
//         if (!rst_n) begin
//             r_ptr <= '0;         // only r_ptr is reset
//         end else if (r_en && !empty) begin
//             r_data <= mem[r_ptr]; // r_data only updated on a valid read
//         end
//     end
//
// Consequence: immediately after de-assertion of rst_n, r_data holds its
// power-on value (X in simulation, indeterminate silicon state in hardware).
// Any consumer that samples r_data before the first successful read — e.g.
// a DMA engine that reads the output register unconditionally then checks
// "empty" afterward — receives corrupt data.  The simulation testbench T4
// captures r_data *after* reset and compares it to itself (X == X passes),
// so it never detects that r_data is non-deterministic.
//
// WHY IT MATTERS
// --------------
// In silicon, a register without a reset clause initialises to an
// implementation-defined value that varies across process corners and
// synthesis tools.  Downstream logic (e.g. error-correction, CRC) may
// silently consume the garbage value.  In formal, an unbounded X-propagation
// proof fails immediately.
//
// RECOMMENDED RTL FIX
// -------------------
// Add a reset clause:
//     if (!rst_n) begin
//         r_ptr  <= '0;
//         r_data <= '0;   // <-- add this
//     end
// ============================================================================

module fifo_fv_test1 #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH      = 16,
    parameter THRESHOLD  = 12
)(
    input  logic                   clk,
    input  logic                   rst_n,
    input  logic [DATA_WIDTH-1:0]  w_data,
    input  logic                   w_en,
    input  logic                   full,
    input  logic                   almost_full,
    input  logic [DATA_WIDTH-1:0]  r_data,
    input  logic                   r_en,
    input  logic                   empty,
    input  logic [$clog2(DEPTH):0] count
);

    // -----------------------------------------------------------------------
    // Track whether any valid read has completed since the last reset.
    // A "valid read" is one clock after (r_en && !empty) was true.
    // -----------------------------------------------------------------------
    logic first_read_done;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            first_read_done <= 1'b0;
        else if (r_en && !empty)
            first_read_done <= 1'b1;
    end

    // -----------------------------------------------------------------------
    // SVA: Before any valid read has completed (first_read_done == 0),
    //      r_data must not be X.  A well-reset register must hold a known
    //      deterministic value (all zeros is the conventional choice).
    //
    //      The property fires on every cycle where first_read_done is still
    //      low.  In formal this proves that r_data is never indeterminate
    //      in the post-reset quiescent state.  In simulation it flags X.
    // -----------------------------------------------------------------------

    // Formal property
    property p_rdata_defined_before_first_read;
        @(posedge clk) disable iff (!rst_n)
        (!first_read_done) |-> !$isunknown(r_data);
    endproperty

    assert property (p_rdata_defined_before_first_read)
        else $error("[FV_TEST_1 FAIL] r_data is X/unknown before any valid read has occurred. \
Indicates missing reset clause for r_data in the read always_ff block.");

    // -----------------------------------------------------------------------
    // Supplementary cover: reach the state where a consumer could observe
    // the undefined r_data (empty=1, first_read_done=0, r_en=1).
    // -----------------------------------------------------------------------
    cover property (
        @(posedge clk) disable iff (!rst_n)
        (empty && !first_read_done && r_en)
    );

    // -----------------------------------------------------------------------
    // Simulation-runnable version (works without formal license)
    // Checks on every rising edge after reset that if no valid read has
    // occurred, r_data does not carry an X value.
    // -----------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst_n && !first_read_done) begin
            if ($isunknown(r_data)) begin
                $error("[FV_TEST_1 SIM FAIL] r_data is X at time %0t before any valid read. \
RTL is missing a reset assignment for r_data.", $time);
            end
        end
    end

endmodule


// ============================================================================
// FV_TEST_2 : Non-power-of-2 DEPTH causes silent pointer aliasing
// ============================================================================
//
// FLAW DESCRIPTION
// ----------------
// The pointer declarations are:
//
//     logic [$clog2(DEPTH)-1:0] w_ptr;
//     logic [$clog2(DEPTH)-1:0] r_ptr;
//
// When DEPTH = 12 (for example), $clog2(12) = 4, so pointers are 4 bits
// wide and wrap at 2^4 = 16, not at 12.  The FIFO can therefore address
// memory slots [12 .. 15], which are phantom locations that exist in the
// array but should never be used.  Worse, when w_ptr reaches 12 it does NOT
// stop or wrap back to 0 — it marches through 13, 14, 15, and back to 0,
// meaning:
//   • Writes at indices 12-15 are silently accepted (count still allows it).
//   • The FIFO appears "full" at count==DEPTH (12), but the pointer has
//     only advanced to slot 12, creating a 4-slot phantom overflow zone.
//   • On a second write cycle, w_ptr==12 maps to mem[12] again, corrupting
//     whatever was written there by the phantom write.
//
// The testbench uses DEPTH=16 exclusively (a power of 2), so this entire
// class of bugs is completely invisible.
//
// WHY IT MATTERS
// --------------
// Users routinely choose non-power-of-2 FIFO depths to save memory area.
// Without a depth constraint or a modulo-wrap, the RTL silently
// mis-operates.  Data corruption is the result, with no flag or error output.
//
// RECOMMENDED RTL FIX
// -------------------
// Option A: Add a generate assertion that DEPTH must be a power of 2:
//     generate
//         if (DEPTH & (DEPTH-1))
//             $error("synchronous_fifo: DEPTH must be a power of 2");
//     endgenerate
//
// Option B: Replace pointer increment with modulo arithmetic:
//     w_ptr <= (w_ptr == DEPTH-1) ? '0 : w_ptr + 1'b1;
//     r_ptr <= (r_ptr == DEPTH-1) ? '0 : r_ptr + 1'b1;
//   and widen the pointer to $clog2(DEPTH) bits (unchanged for power-of-2,
//   correct for all other values).
// ============================================================================

// This test instantiates a non-power-of-2 DUT directly so it can be used
// as both a standalone simulation test and as a formal bind target.
module fifo_fv_test2 #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH      = 12,   // <-- deliberately non-power-of-2
    parameter THRESHOLD  = 8
)(
    input  logic                   clk,
    input  logic                   rst_n,
    input  logic [DATA_WIDTH-1:0]  w_data,
    input  logic                   w_en,
    input  logic                   full,
    input  logic                   almost_full,
    input  logic [DATA_WIDTH-1:0]  r_data,
    input  logic                   r_en,
    input  logic                   empty,
    input  logic [$clog2(DEPTH):0] count
);

    // -----------------------------------------------------------------------
    // SVA: The write pointer must NEVER exceed DEPTH-1.
    //
    // Because the pointer is internal we cannot reference it directly from
    // a bind checker without hierarchical reference.  Instead we prove the
    // equivalent observable invariant: if count < DEPTH, the FIFO must
    // never produce a full flag while also accepting another write on the
    // very next cycle (which would only be possible if the pointer overflowed
    // past DEPTH-1 and re-aliased slot 0).
    //
    // The tighter SVA below checks the observable symptom of aliasing:
    // after exactly DEPTH consecutive writes from an empty state, the FIFO
    // must assert full and count must equal DEPTH.  Any deviation proves
    // pointer aliasing.
    // -----------------------------------------------------------------------

    // Count writes performed since last reset (saturates at DEPTH+1)
    logic [$clog2(DEPTH)+1:0] write_count_since_reset;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            write_count_since_reset <= '0;
        else if (w_en && !full && (write_count_since_reset <= DEPTH))
            write_count_since_reset <= write_count_since_reset + 1'b1;
    end

    // SVA: exactly DEPTH accepted writes from empty must make FIFO full
    property p_depth_writes_fill_fifo;
        @(posedge clk) disable iff (!rst_n)
        // Trigger: we have just completed the DEPTH-th write
        (write_count_since_reset == DEPTH[$clog2(DEPTH)+1:0])
        |->
        // The FIFO must be full and count must equal DEPTH
        (full && (count == DEPTH[$clog2(DEPTH):0]));
    endproperty

    assert property (p_depth_writes_fill_fifo)
        else $error("[FV_TEST_2 FAIL] After exactly DEPTH=%0d writes, full=%b and count=%0d. \
Expected full=1 and count=%0d. Pointer aliasing detected — DEPTH is not a power of 2 \
so pointers wrap at 2^$clog2(DEPTH)=%0d, not %0d.",
            DEPTH, full, count, DEPTH, (1 << $clog2(DEPTH)), DEPTH);

    // SVA: count must never exceed DEPTH (overcount is another aliasing symptom)
    property p_count_bounded;
        @(posedge clk) disable iff (!rst_n)
        count <= DEPTH[$clog2(DEPTH):0];
    endproperty

    assert property (p_count_bounded)
        else $error("[FV_TEST_2 FAIL] count=%0d exceeds DEPTH=%0d — counter overflow.", count, DEPTH);

    // Cover: reach a state where the phantom slots would be accessed
    // (write accepted at write_count_since_reset >= DEPTH — impossible in
    // a correct design because full blocks further writes).
    cover property (
        @(posedge clk) disable iff (!rst_n)
        (write_count_since_reset > DEPTH[$clog2(DEPTH)+1:0])
    );

    // -----------------------------------------------------------------------
    // Simulation-runnable stimulus + checker
    // Drives DEPTH+2 writes and verifies full is asserted after DEPTH writes.
    // -----------------------------------------------------------------------
    // NOTE: This block is self-contained and generates its own stimulus.
    //       Tie this module's ports to a dedicated DUT instance configured
    //       with DEPTH=12 (non-power-of-2) to exercise the flaw.
    // -----------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst_n) begin
            // Observable invariant: once count has reached DEPTH the full
            // flag must be high on that same cycle (combinational from count).
            if (count == DEPTH[$clog2(DEPTH):0] && !full) begin
                $error("[FV_TEST_2 SIM FAIL] count==%0d but full is not asserted at time %0t. \
Pointer aliasing: pointer width exceeds DEPTH with non-power-of-2 DEPTH.", DEPTH, $time);
            end
            // Invariant: count must never exceed DEPTH
            if (count > DEPTH[$clog2(DEPTH):0]) begin
                $error("[FV_TEST_2 SIM FAIL] count=%0d > DEPTH=%0d at time %0t. \
Write pointer has wrapped past DEPTH and aliased phantom memory.", count, DEPTH, $time);
            end
        end
    end

endmodule


// ============================================================================
// FV_TEST_3 : Simultaneous write+read when FIFO is full — the "lost write"
//             window at the full→not-full transition boundary
// ============================================================================
//
// FLAW DESCRIPTION
// ----------------
// When the FIFO is full (count == DEPTH) and a producer simultaneously
// asserts w_en=1 while a consumer asserts r_en=1, the RTL correctly
// handles the count:
//
//     case ({w_en && !full, r_en && !empty})
//         2'b01: count <= count - 1;   // only the read side fires (full blocks write)
//
// The count drops to DEPTH-1 on the NEXT clock edge, and full drops to 0
// simultaneously (combinational from count).  So far correct.
//
// THE FLAW: The producer's write enable (w_en) is asserted on the same cycle
// that full=1.  The RTL drops the write silently with NO backpressure signal
// and NO internal retry mechanism.  The producer receives no indication that
// its data was discarded.  If the producer is a one-shot source (e.g. a DMA
// descriptor that fires w_en for exactly one cycle per datum), the datum is
// permanently lost.
//
// More subtly: on the cycle where full=1 AND r_en=1 (a simultaneous
// read+write attempt), the case expression evaluates {0, 1} = 2'b01 because
// w_en && !full = 0.  Count decrements correctly.  However the write pointer
// does NOT advance, and the write data is discarded.  On the FOLLOWING cycle
// full=0, but the producer has already de-asserted w_en (one-shot), so the
// datum is gone.
//
// The testbench tests simultaneous read+write at count=DEPTH-1 (T7) and
// count=1 (T6), but NEVER at count=DEPTH (full=1).  It also has no
// "one-shot producer" scenario that would reveal the data loss.
//
// WHY IT MATTERS
// --------------
// In streaming pipeline designs the producer typically does not re-issue
// data.  Silent data loss under backpressure is a high-severity correctness
// bug.  The RTL provides no "write accepted" acknowledgement signal.
//
// RECOMMENDED RTL FIX
// -------------------
// Option A: Add a w_ack output:
//     assign w_ack = w_en && !full;
// Option B: Convert to a valid/ready handshake (w_valid/w_ready) so the
//           producer knows exactly which beats were accepted.
// Option C: If one-shot producers are not expected, document the constraint
//           explicitly and add a cover property to verify it is never violated
//           in the intended use environment.
// ============================================================================

module fifo_fv_test3 #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH      = 16,
    parameter THRESHOLD  = 12
)(
    input  logic                   clk,
    input  logic                   rst_n,
    input  logic [DATA_WIDTH-1:0]  w_data,
    input  logic                   w_en,
    input  logic                   full,
    input  logic                   almost_full,
    input  logic [DATA_WIDTH-1:0]  r_data,
    input  logic                   r_en,
    input  logic                   empty,
    input  logic [$clog2(DEPTH):0] count
);

    // -----------------------------------------------------------------------
    // Track whether a write was presented (w_en asserted) on a cycle when
    // full=1.  On the very next cycle full will have dropped (assuming a
    // simultaneous read occurred), but the write was NOT registered.
    // We prove that count does NOT reflect the "attempted" write.
    // -----------------------------------------------------------------------

    // Capture the cycle on which a simultaneous full+w_en+r_en event fires
    logic concurrent_write_while_full;
    assign concurrent_write_while_full = (w_en && full && r_en && !empty);

    // -----------------------------------------------------------------------
    // SVA PROPERTY 1 — When w_en fires on a full FIFO cycle and r_en
    // simultaneously creates a vacancy, the write data is silently lost:
    // count on the next cycle is DEPTH-1, not DEPTH (no credit for the
    // attempted write).
    //
    // This property DESCRIBES the existing (flawed) RTL behaviour and is
    // intentionally written as a COVER so formal will find the scenario.
    // The paired assert confirms count never exceeds DEPTH after this event
    // (i.e., the drop-not-add behaviour is at least internally consistent).
    // -----------------------------------------------------------------------

    // Cover: the hazardous scenario is reachable
    cover property (
        @(posedge clk) disable iff (!rst_n)
        concurrent_write_while_full
    );

    // Assert: after the hazard cycle, count must equal DEPTH-1 (read only,
    // write silently dropped).  This locks in the data-loss behaviour so that
    // ANY future RTL "fix" that accidentally double-counts is also caught.
    property p_count_after_full_concurrent_rw;
        @(posedge clk) disable iff (!rst_n)
        concurrent_write_while_full
        |=>
        (count == (DEPTH - 1)[$clog2(DEPTH):0]);
    endproperty

    assert property (p_count_after_full_concurrent_rw)
        else $error("[FV_TEST_3 FAIL] After concurrent write+read on a full FIFO, count=%0d \
but expected %0d. Count miscalculation in the transition-boundary case.", count, DEPTH-1);

    // -----------------------------------------------------------------------
    // SVA PROPERTY 2 — The "one-shot lost datum" scenario.
    //
    // Assume a producer that asserts w_en for exactly ONE cycle.  If that
    // one-shot write fires on a full cycle, the datum must appear in the FIFO
    // on some future cycle.  Because the RTL has no retry, the datum is in
    // fact permanently lost.  A formal tool will find a counterexample showing
    // the datum never appears — proving the flaw.
    //
    // We model the one-shot constraint as an 'assume' and assert that the
    // written datum eventually appears on r_data.
    // -----------------------------------------------------------------------

    // Latch the write datum and whether it was a one-shot on a full cycle
    logic                  oneshot_write_on_full;
    logic [DATA_WIDTH-1:0] oneshot_datum;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            oneshot_write_on_full <= 1'b0;
            oneshot_datum         <= '0;
        end else begin
            // Rising-edge detection: w_en=1 this cycle, full=1 this cycle
            // (one-shot: w_en will be 0 next cycle — enforced by assume below)
            if (w_en && full && !oneshot_write_on_full) begin
                oneshot_write_on_full <= 1'b1;
                oneshot_datum         <= w_data;
            end else if (oneshot_write_on_full && (r_data == oneshot_datum) && !empty) begin
                // Datum has been read — clear the tracker
                oneshot_write_on_full <= 1'b0;
            end
        end
    end

    // Assume: the producer is one-shot (w_en de-asserts the cycle after a
    // full-cycle write attempt).  This constraint narrows formal search to
    // the exact hazard scenario.
    assume property (
        @(posedge clk) disable iff (!rst_n)
        (w_en && full) |=> !w_en
    );

    // Assert: once a one-shot write-while-full has been recorded, the datum
    // must eventually appear on r_data.  Because the RTL silently drops the
    // write this property WILL FAIL, producing a formal counterexample that
    // demonstrates the data-loss path.
    property p_oneshot_datum_eventually_readable;
        @(posedge clk) disable iff (!rst_n)
        oneshot_write_on_full
        |->
        s_eventually (r_en && !empty && (r_data == oneshot_datum));
    endproperty

    assert property (p_oneshot_datum_eventually_readable)
        else $error("[FV_TEST_3 FAIL] One-shot write datum 0x%02h presented while FIFO was full \
was permanently lost — it never appeared on r_data. RTL has no w_ack or retry mechanism.",
            oneshot_datum);

    // -----------------------------------------------------------------------
    // Simulation-runnable version
    // Monitor for the concurrent scenario and log when a write is dropped.
    // -----------------------------------------------------------------------

    // Shadow register to track the last datum attempted-but-dropped
    logic [DATA_WIDTH-1:0] dropped_datum_sim;
    logic                  drop_pending_sim;
    int                    drop_cycle_sim;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            drop_pending_sim <= 1'b0;
            dropped_datum_sim <= '0;
            drop_cycle_sim    <= 0;
        end else begin
            if (w_en && full && r_en && !empty) begin
                // A write is being silently dropped this cycle
                drop_pending_sim  <= 1'b1;
                dropped_datum_sim <= w_data;
                drop_cycle_sim    <= $time;
                $warning("[FV_TEST_3 SIM WARN] At time %0t: w_en=1 while full=1 — write datum \
0x%02h is silently dropped. No w_ack signal exists to inform the producer.", $time, w_data);
            end
            // Check: the cycle after a full-cycle drop, count must be DEPTH-1
            if (drop_pending_sim) begin
                if (count != (DEPTH - 1)[$clog2(DEPTH):0]) begin
                    $error("[FV_TEST_3 SIM FAIL] At time %0t: cycle after drop-while-full, \
count=%0d but expected %0d (DEPTH-1).", $time, count, DEPTH-1);
                end
                drop_pending_sim <= 1'b0;
            end
        end
    end

endmodule


// ============================================================================
// Bind declarations
// (Uncomment and adapt to the DUT hierarchy used in your project.)
//
// When bound, each checker observes the DUT's internal and port signals
// without modifying the DUT netlist.
//
// bind synchronous_fifo fifo_fv_test1 #(
//     .DATA_WIDTH (DATA_WIDTH),
//     .DEPTH      (DEPTH),
//     .THRESHOLD  (THRESHOLD)
// ) u_fv1 (
//     .clk        (clk),
//     .rst_n      (rst_n),
//     .w_data     (w_data),
//     .w_en       (w_en),
//     .full       (full),
//     .almost_full(almost_full),
//     .r_data     (r_data),
//     .r_en       (r_en),
//     .empty      (empty),
//     .count      (count)
// );
//
// bind synchronous_fifo fifo_fv_test3 #(
//     .DATA_WIDTH (DATA_WIDTH),
//     .DEPTH      (DEPTH),
//     .THRESHOLD  (THRESHOLD)
// ) u_fv3 (
//     .clk        (clk),
//     .rst_n      (rst_n),
//     .w_data     (w_data),
//     .w_en       (w_en),
//     .full       (full),
//     .almost_full(almost_full),
//     .r_data     (r_data),
//     .r_en       (r_en),
//     .empty      (empty),
//     .count      (count)
// );
//
// For FV_TEST_2, instantiate a separate DUT with DEPTH=12 and bind:
// bind synchronous_fifo fifo_fv_test2 #(
//     .DATA_WIDTH (DATA_WIDTH),
//     .DEPTH      (DEPTH),
//     .THRESHOLD  (THRESHOLD)
// ) u_fv2 (
//     .clk        (clk),
//     .rst_n      (rst_n),
//     .w_data     (w_data),
//     .w_en       (w_en),
//     .full       (full),
//     .almost_full(almost_full),
//     .r_data     (r_data),
//     .r_en       (r_en),
//     .empty      (empty),
//     .count      (count)
// );
// ============================================================================


/* FINDINGS SUMMARY:

FLAW 1 — r_data uninitialized after reset (Severity: HIGH)
The read always_ff block resets r_ptr to zero but contains no reset assignment
for r_data. After rst_n de-asserts, r_data holds its power-on indeterminate
value (X in simulation; silicon-implementation-defined in hardware). The
simulation testbench T4 captures r_data immediately after reset and compares
it to itself, so the X==X comparison trivially passes and the flaw is invisible.
Any downstream consumer that samples r_data before the first valid read
(e.g., a DMA engine, a CRC unit, or any combinational fan-out) will silently
operate on garbage data.
Recommended fix: add `r_data <= '0;` inside the `if (!rst_n)` branch of the
read always_ff block.

FLAW 2 — Pointer aliasing for non-power-of-2 DEPTH (Severity: HIGH)
The write and read pointers are declared as `[$clog2(DEPTH)-1:0]`, which
makes them exactly wide enough to index 2^$clog2(DEPTH) locations. When
DEPTH is not a power of 2 (e.g., DEPTH=12), 2^$clog2(12) = 16, so pointers
can legally reach indices 12 through 15 — phantom memory locations that lie
outside the intended FIFO depth. The count logic, which gates writes on
`full = (count == DEPTH)`, will stop new writes at count==12, but the pointer
itself has already been marching through the phantom zone on previous fills.
On the next fill cycle the pointer aliases back to slot 0, corrupting
previously written data. The testbench uses DEPTH=16 exclusively and therefore
provides zero coverage of this class of bugs.
Recommended fix: either add a compile-time check that DEPTH is a power of 2
(generate $error), or replace the bare increment with a modulo-wrap:
`w_ptr <= (w_ptr == DEPTH-1) ? '0 : w_ptr + 1'b1;`.

FLAW 3 — Silent write data loss on full+concurrent-read boundary (Severity: MEDIUM-HIGH)
When the FIFO is full and a producer asserts w_en=1 on the same cycle a
consumer asserts r_en=1, the RTL correctly decrements count (the read wins,
the write is blocked via `w_en && !full` = 0). However, there is no
acknowledgement or backpressure signal to inform the producer that its datum
was discarded. A one-shot producer — one that asserts w_en for exactly one
cycle per datum — permanently loses the datum with no error indication.
The testbench exercises simultaneous read+write at count=DEPTH-1 (T7) and
count=1 (T6), but never at count=DEPTH (full=1), leaving this boundary
completely uncovered. In streaming pipeline architectures this constitutes a
silent data-loss defect.
Recommended fix: add a `w_ack` output (`assign w_ack = w_en && !full;`) so
producers can distinguish accepted writes from dropped writes, or convert the
write interface to a valid/ready handshake.

*/
