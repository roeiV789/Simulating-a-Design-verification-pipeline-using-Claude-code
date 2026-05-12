// rr_arbiter.sv
module rr_arbiter (
    input  logic       clk,
    input  logic       rst_n,
    input  logic [3:0] req,   // 4 separate request lines
    output logic [3:0] gnt    // 4 separate grant lines
);

    logic [1:0] pointer; // Tracks who had the last grant

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pointer <= 2'b00;
            gnt     <= 4'b0000;
        end else begin
            gnt <= 4'b0000; // Default: no grant
            
            // Fixed priority starting from the pointer
            case (1'b1)
                req[(pointer+1)%4]: begin 
                    gnt[(pointer+1)%4] <= 1'b1;
                    pointer <= (pointer+1)%4;
                end
                req[(pointer+2)%4]: begin 
                    gnt[(pointer+2)%4] <= 1'b1;
                    pointer <= (pointer+2)%4;
                end
                req[(pointer+3)%4]: begin 
                    gnt[(pointer+3)%4] <= 1'b1;
                    pointer <= (pointer+3)%4;
                end
                req[pointer]: begin 
                    gnt[pointer] <= 1'b1;
                    pointer <= pointer;
                end
            endcase
        end
    end
endmodule