// simple_alu.sv
module simple_alu #(
    parameter WIDTH = 8
)(
    input  logic [WIDTH-1:0] a,
    input  logic [WIDTH-1:0] b,
    input  logic [2:0]       op, // 0: ADD, 1: SUB, 2: AND, 3: OR, 4: XOR, 5: SLT
    output logic [WIDTH-1:0] result,
    output logic             zero,
    output logic             overflow
);

    always_comb begin
        result = '0;
        case (op)
            3'b000: result = a + b;
            3'b001: result = a - b;
            3'b010: result = a & b;
            3'b011: result = a | b;
            3'b100: result = a ^ b;
            3'b101: result = (a < b) ? 1'b1 : 1'b0; // Set Less Than
            default: result = '0;
        endcase
    end

    assign zero = (result == 0);

    
    assign overflow = (op == 3'b000) && (result < a); 

endmodule