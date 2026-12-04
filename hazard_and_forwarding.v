`timescale 1ns / 1ps

// Resolves RAW Data Hazards by bypassing results from EX/MEM or MEM/WB to EX
module forwarding_unit(
    input [4:0] ID_EX_rs1,
    input [4:0] ID_EX_rs2,
    input [4:0] EX_MEM_rd,
    input EX_MEM_RegWrite,
    input [4:0] MEM_WB_rd,
    input MEM_WB_RegWrite,
    output reg [1:0] ForwardA,
    output reg [1:0] ForwardB
);
    always @(*) begin
        // Default: take operand from ID/EX register
        ForwardA = 2'b00;
        ForwardB = 2'b00;

        // EX Hazard (highest priority - most recent instruction)
        if (EX_MEM_RegWrite && (EX_MEM_rd != 5'd0) && (EX_MEM_rd == ID_EX_rs1))
            ForwardA = 2'b10;
        else if (MEM_WB_RegWrite && (MEM_WB_rd != 5'd0) && (MEM_WB_rd == ID_EX_rs1))
            ForwardA = 2'b01;

        if (EX_MEM_RegWrite && (EX_MEM_rd != 5'd0) && (EX_MEM_rd == ID_EX_rs2))
            ForwardB = 2'b10;
        else if (MEM_WB_RegWrite && (MEM_WB_rd != 5'd0) && (MEM_WB_rd == ID_EX_rs2))
            ForwardB = 2'b01;
    end
endmodule

// Resolves Load-Use Stalls (1 cycle bubble) and Branch Flushes
module hazard_detection_unit(
    input ID_EX_MemRead,
    input [4:0] ID_EX_rd,
    input [4:0] IF_ID_rs1,
    input [4:0] IF_ID_rs2,
    input branch_taken,
    output reg pc_write,
    output reg IF_ID_write,
    output reg IF_ID_flush,
    output reg ID_EX_flush
);
    always @(*) begin
        pc_write    = 1'b1;
        IF_ID_write = 1'b1;
        IF_ID_flush = 1'b0;
        ID_EX_flush = 1'b0;

        // 1. Control Hazard: Branch taken in EX -> flush IF/ID and ID/EX
        if (branch_taken) begin
            IF_ID_flush = 1'b1;
            ID_EX_flush = 1'b1;
        end
        // 2. Load-Use Data Hazard: lw in EX followed immediately by dependent instr in ID
        else if (ID_EX_MemRead && (ID_EX_rd != 5'd0) &&
                ((ID_EX_rd == IF_ID_rs1) || (ID_EX_rd == IF_ID_rs2))) begin
            pc_write    = 1'b0; // Freeze PC
            IF_ID_write = 1'b0; // Freeze IF/ID
            ID_EX_flush = 1'b1; // Insert NOP bubble into EX
        end
    end
endmodule
