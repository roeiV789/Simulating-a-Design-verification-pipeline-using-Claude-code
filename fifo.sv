// synchronous_fifo.sv

module synchronous_fifo #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 16,
    parameter THRESHOLD = 12 // Trigger 'almost_full' at this level
)(
    input  logic                  clk,
    input  logic                  rst_n,

    // Write Interface
    input  logic [DATA_WIDTH-1:0] w_data,
    input  logic                  w_en,
    output logic                  full,
    output logic                  almost_full,

    // Read Interface
    output logic [DATA_WIDTH-1:0] r_data,
    input  logic                  r_en,
    output logic                  empty,

    // Status
    output logic [$clog2(DEPTH):0] count
);

    // Internal memory and pointers
    logic [DATA_WIDTH-1:0] mem [DEPTH];
    logic [$clog2(DEPTH)-1:0] w_ptr;
    logic [$clog2(DEPTH)-1:0] r_ptr;

    // --- Write Logic ---
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_ptr <= '0;
        end else if (w_en && !full) begin
            mem[w_ptr] <= w_data;
            w_ptr <= w_ptr + 1'b1;
        end
    end

    // --- Read Logic ---
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_ptr <= '0;
        end else if (r_en && !empty) begin
            r_data <= mem[r_ptr];
            r_ptr <= r_ptr + 1'b1;
        end
    end

    // --- Status Counter Logic ---
    // Tracks number of elements to determine full/empty/threshold
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count <= '0;
        end else begin
            case ({w_en && !full, r_en && !empty})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                2'b11: count <= count; // Simultaneous read/write
                default: count <= count;
            endcase
        end
    end

    // --- Flag Assignments ---
    assign empty = (count == 0);
    assign full  = (count == DEPTH);
    
    assign almost_full = (count >= THRESHOLD);

endmodule