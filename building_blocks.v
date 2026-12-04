`timescale 1ns / 1ps

module program_counter(
    input clk,
    input reset,
    input pc_write,          // From Hazard Unit (0 = stall PC)
    input [31:0] PC_in,
    output reg [31:0] PC_out
);
    always @(posedge clk or posedge reset) begin
        if (reset)
            PC_out <= 32'b0;
        else if (pc_write)
            PC_out <= PC_in;
    end
endmodule

module pc_plus_four(
    input [31:0] fromPC,
    output [31:0] NextPC
);
    assign NextPC = fromPC + 32'd4;
endmodule

module adder(
    input [31:0] in_1,
    input [31:0] in_2,
    output [31:0] sum
);
    assign sum = in_1 + in_2;
endmodule

module mux2(
    input sel,
    input [31:0] A, B,
    output [31:0] out
);
    assign out = (sel == 1'b0) ? A : B;
endmodule

module mux3(
    input [1:0] sel,
    input [31:0] A, B, C,
    output reg [31:0] out
);
    always @(*) begin
        case (sel)
            2'b00: out = A;
            2'b01: out = B;
            2'b10: out = C;
            default: out = A;
        endcase
    end
endmodule

module instruction_memory(
    input [31:0] read_address,
    output [31:0] instruction_out
);
    reg [31:0] I_Mem [0:63];
    integer k;
    initial begin
        for (k = 0; k < 64; k = k + 1)
            I_Mem[k] = 32'h00000013; // NOP
        I_Mem[0] = 32'h00A00093;     // addi x1, x0, 10
        I_Mem[1] = 32'h01400113;     // addi x2, x0, 20
        I_Mem[2] = 32'h002081B3;     // add  x3, x1, x2
        I_Mem[3] = 32'h00302023;     // sw   x3, 0(x0)
        I_Mem[4] = 32'h00002283;     // lw   x5, 0(x0)
        I_Mem[5] = 32'h00128333;     // add  x6, x5, x1
    end
    assign instruction_out = I_Mem[read_address[7:2]];
endmodule

module register_file(
    input clk,
    input reset,
    input RegWrite,
    input [4:0] rs1,
    input [4:0] rs2,
    input [4:0] rd,
    input [31:0] Write_data,
    output [31:0] read_data1,
    output [31:0] read_data2
);
    reg [31:0] Registers [0:31];
    integer k;

    // Write on falling edge (or internal forwarding) so WB and ID in same cycle see fresh data
    always @(negedge clk or posedge reset) begin
        if (reset) begin
            for (k = 0; k < 32; k = k + 1)
                Registers[k] <= 32'b0;
        end
        else if (RegWrite && (rd != 5'd0)) begin
            Registers[rd] <= Write_data; // x0 is always hardwired to 0
        end
    end

    assign read_data1 = (rs1 == 5'd0) ? 32'b0 : Registers[rs1];
    assign read_data2 = (rs2 == 5'd0) ? 32'b0 : Registers[rs2];
endmodule

module immediate_generator(
    input [6:0] Opcode,
    input [31:0] instruction,
    output reg [31:0] ImmExt
);
    always @(*) begin
        case (Opcode)
            7'b0000011, // I-type: lw
            7'b0010011: // I-type: addi
                ImmExt = {{20{instruction[31]}}, instruction[31:20]};
            7'b0100011: // S-type: sw
                ImmExt = {{20{instruction[31]}}, instruction[31:25], instruction[11:7]};
            7'b1100011: // B-type: beq
                ImmExt = {{19{instruction[31]}}, instruction[31], instruction[7], instruction[30:25], instruction[11:8], 1'b0};
            default:
                ImmExt = 32'b0;
        endcase
    end
endmodule

module control_unit(
    input [6:0] opcode,
    output reg [1:0] ALUOp,
    output reg Branch,
    output reg MemRead,
    output reg MemtoReg,
    output reg MemWrite,
    output reg ALUSrc,
    output reg RegWrite
);
    always @(*) begin
        // Safe defaults
        {ALUSrc, MemtoReg, RegWrite, MemRead, MemWrite, Branch, ALUOp} = 8'b000000_00;
        case (opcode)
            7'b0110011: begin // R-type (add, sub, and, or)
                RegWrite = 1'b1;
                ALUOp    = 2'b10;
            end
            7'b0010011: begin // I-type ALU (addi)
                ALUSrc   = 1'b1;
                RegWrite = 1'b1;
                ALUOp    = 2'b00;
            end
            7'b0000011: begin // Load (lw)
                ALUSrc   = 1'b1;
                MemtoReg = 1'b1;
                RegWrite = 1'b1;
                MemRead  = 1'b1;
                ALUOp    = 2'b00;
            end
            7'b0100011: begin // Store (sw)
                ALUSrc   = 1'b1;
                MemWrite = 1'b1;
                ALUOp    = 2'b00;
            end
            7'b1100011: begin // Branch (beq)
                Branch   = 1'b1;
                ALUOp    = 2'b01;
            end
        endcase
    end
endmodule

module ALU_Control(
    input fun7,
    input [2:0] fun3,
    input [1:0] ALUOp,
    output reg [3:0] Control_out
);
    always @(*) begin
        case (ALUOp)
            2'b00: Control_out = 4'b0010; // ADD (lw, sw, addi)
            2'b01: Control_out = 4'b0110; // SUB (beq)
            2'b10: begin
                case ({fun7, fun3})
                    4'b0_000: Control_out = 4'b0010; // ADD
                    4'b1_000: Control_out = 4'b0110; // SUB
                    4'b0_111: Control_out = 4'b0000; // AND
                    4'b0_110: Control_out = 4'b0001; // OR
                    default:  Control_out = 4'b0010;
                endcase
            end
            default: Control_out = 4'b0010;
        endcase
    end
endmodule

module ALU(
    input [31:0] A,
    input [31:0] B,
    input [3:0] control,
    output zero,
    output reg [31:0] result
);
    always @(*) begin
        case (control)
            4'b0000: result = A & B;
            4'b0001: result = A | B;
            4'b0010: result = A + B;
            4'b0110: result = A - B;
            default: result = 32'b0;
        endcase
    end
    assign zero = (result == 32'b0);
endmodule

module data_memory(
    input clk, reset, MemWrite, MemRead,
    input [31:0] address, Write_data,
    output [31:0] MemData_out
);
    reg [31:0] D_Memory [0:63];
    integer k;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            for (k = 0; k < 64; k = k + 1)
                D_Memory[k] <= 32'b0;
        end
        else if (MemWrite) begin
            D_Memory[address[7:2]] <= Write_data;
        end
    end

    assign MemData_out = (MemRead) ? D_Memory[address[7:2]] : 32'b0;
endmodule
