`timescale 1ns / 1ps

module riscv_pipelined_top(
    input clk,
    input reset,
    output [31:0] debug_pc,
    output [31:0] debug_alu_result,
    output [31:0] debug_wb_data
);
    // ================= STAGE 1: IF (Instruction Fetch) =================
    wire [31:0] pc_current, pc_next, pc_plus4, branch_target, instruction_if;
    wire pc_write, IF_ID_write, IF_ID_flush, ID_EX_flush, branch_taken;

    mux2 pc_mux(
        .sel(branch_taken),
        .A(pc_plus4),
        .B(branch_target),
        .out(pc_next)
    );

    program_counter PC(
        .clk(clk),
        .reset(reset),
        .pc_write(pc_write),
        .PC_in(pc_next),
        .PC_out(pc_current)
    );

    pc_plus_four PC_ADD4(
        .fromPC(pc_current),
        .NextPC(pc_plus4)
    );

    instruction_memory IMEM(
        .read_address(pc_current),
        .instruction_out(instruction_if)
    );

    // ----------------- IF/ID Pipeline Register -----------------
    reg [31:0] IF_ID_pc, IF_ID_instr;
    always @(posedge clk or posedge reset) begin
        if (reset || IF_ID_flush) begin
            IF_ID_pc    <= 32'b0;
            IF_ID_instr <= 32'h00000013; // NOP (addi x0, x0, 0)
        end
        else if (IF_ID_write) begin
            IF_ID_pc    <= pc_current;
            IF_ID_instr <= instruction_if;
        end
    end

    // ================= STAGE 2: ID (Instruction Decode) =================
    wire [6:0] opcode_id = IF_ID_instr[6:0];
    wire [4:0] rd_id     = IF_ID_instr[11:7];
    wire [2:0] fun3_id   = IF_ID_instr[14:12];
    wire [4:0] rs1_id    = IF_ID_instr[19:15];
    wire [4:0] rs2_id    = IF_ID_instr[24:20];
    wire       fun7_id   = IF_ID_instr[30];

    wire [1:0] ALUOp_id;
    wire Branch_id, MemRead_id, MemtoReg_id, MemWrite_id, ALUSrc_id, RegWrite_id;
    wire [31:0] rd1_id, rd2_id, imm_id;

    // WB signals declared here for register file writeback
    wire [31:0] wb_write_data;
    reg  [4:0]  MEM_WB_rd;
    reg         MEM_WB_RegWrite;

    control_unit CTRL(
        .opcode(opcode_id),
        .ALUOp(ALUOp_id),
        .Branch(Branch_id),
        .MemRead(MemRead_id),
        .MemtoReg(MemtoReg_id),
        .MemWrite(MemWrite_id),
        .ALUSrc(ALUSrc_id),
        .RegWrite(RegWrite_id)
    );

    register_file RF(
        .clk(clk),
        .reset(reset),
        .RegWrite(MEM_WB_RegWrite),
        .rs1(rs1_id),
        .rs2(rs2_id),
        .rd(MEM_WB_rd),
        .Write_data(wb_write_data),
        .read_data1(rd1_id),
        .read_data2(rd2_id)
    );

    immediate_generator IMMGEN(
        .Opcode(opcode_id),
        .instruction(IF_ID_instr),
        .ImmExt(imm_id)
    );

    // ----------------- ID/EX Pipeline Register -----------------
    reg [1:0]  ID_EX_ALUOp;
    reg        ID_EX_Branch, ID_EX_MemRead, ID_EX_MemtoReg, ID_EX_MemWrite, ID_EX_ALUSrc, ID_EX_RegWrite;
    reg [31:0] ID_EX_pc, ID_EX_rd1, ID_EX_rd2, ID_EX_imm;
    reg [4:0]  ID_EX_rs1, ID_EX_rs2, ID_EX_rd;
    reg [2:0]  ID_EX_fun3;
    reg        ID_EX_fun7;

    always @(posedge clk or posedge reset) begin
        if (reset || ID_EX_flush) begin
            {ID_EX_ALUOp, ID_EX_Branch, ID_EX_MemRead, ID_EX_MemtoReg,
             ID_EX_MemWrite, ID_EX_ALUSrc, ID_EX_RegWrite} <= 8'b0;
            ID_EX_pc   <= 32'b0;
            ID_EX_rd1  <= 32'b0;
            ID_EX_rd2  <= 32'b0;
            ID_EX_imm  <= 32'b0;
            ID_EX_rs1  <= 5'b0;
            ID_EX_rs2  <= 5'b0;
            ID_EX_rd   <= 5'b0;
            ID_EX_fun3 <= 3'b0;
            ID_EX_fun7 <= 1'b0;
        end
        else begin
            ID_EX_ALUOp    <= ALUOp_id;
            ID_EX_Branch   <= Branch_id;
            ID_EX_MemRead  <= MemRead_id;
            ID_EX_MemtoReg <= MemtoReg_id;
            ID_EX_MemWrite <= MemWrite_id;
            ID_EX_ALUSrc   <= ALUSrc_id;
            ID_EX_RegWrite <= RegWrite_id;
            ID_EX_pc       <= IF_ID_pc;
            ID_EX_rd1      <= rd1_id;
            ID_EX_rd2      <= rd2_id;
            ID_EX_imm      <= imm_id;
            ID_EX_rs1      <= rs1_id;
            ID_EX_rs2      <= rs2_id;
            ID_EX_rd       <= rd_id;
            ID_EX_fun3     <= fun3_id;
            ID_EX_fun7     <= fun7_id;
        end
    end

    // ================= STAGE 3: EX (Execute) =================
    wire [1:0] ForwardA, ForwardB;
    wire [31:0] alu_in_a, alu_in_b_pre, alu_in_b, alu_result_ex;
    wire [3:0] alu_ctrl_ex;
    wire zero_ex;

    // EX/MEM register signals needed for forwarding
    reg [31:0] EX_MEM_alu_result;
    reg [4:0]  EX_MEM_rd;
    reg        EX_MEM_RegWrite;

    mux3 fwd_mux_a(
        .sel(ForwardA),
        .A(ID_EX_rd1),
        .B(wb_write_data),
        .C(EX_MEM_alu_result),
        .out(alu_in_a)
    );

    mux3 fwd_mux_b(
        .sel(ForwardB),
        .A(ID_EX_rd2),
        .B(wb_write_data),
        .C(EX_MEM_alu_result),
        .out(alu_in_b_pre)
    );

    mux2 alu_src_mux(
        .sel(ID_EX_ALUSrc),
        .A(alu_in_b_pre),
        .B(ID_EX_imm),
        .out(alu_in_b)
    );

    ALU_Control ALUCTRL(
        .fun7(ID_EX_fun7),
        .fun3(ID_EX_fun3),
        .ALUOp(ID_EX_ALUOp),
        .Control_out(alu_ctrl_ex)
    );

    ALU MAIN_ALU(
        .A(alu_in_a),
        .B(alu_in_b),
        .control(alu_ctrl_ex),
        .zero(zero_ex),
        .result(alu_result_ex)
    );

    adder BRANCH_ADDER(
        .in_1(ID_EX_pc),
        .in_2(ID_EX_imm),
        .sum(branch_target)
    );

    assign branch_taken = ID_EX_Branch & zero_ex;

    // ----------------- EX/MEM Pipeline Register -----------------
    reg        EX_MEM_MemRead, EX_MEM_MemtoReg, EX_MEM_MemWrite;
    reg [31:0] EX_MEM_write_data;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            {EX_MEM_MemRead, EX_MEM_MemtoReg, EX_MEM_MemWrite, EX_MEM_RegWrite} <= 4'b0;
            EX_MEM_alu_result <= 32'b0;
            EX_MEM_write_data <= 32'b0;
            EX_MEM_rd         <= 5'b0;
        end
        else begin
            EX_MEM_MemRead    <= ID_EX_MemRead;
            EX_MEM_MemtoReg   <= ID_EX_MemtoReg;
            EX_MEM_MemWrite   <= ID_EX_MemWrite;
            EX_MEM_RegWrite   <= ID_EX_RegWrite;
            EX_MEM_alu_result <= alu_result_ex;
            EX_MEM_write_data <= alu_in_b_pre; // Forwarded rs2 for sw
            EX_MEM_rd         <= ID_EX_rd;
        end
    end

    // ================= STAGE 4: MEM (Memory Access) =================
    wire [31:0] mem_read_data_mem;

    data_memory DMEM(
        .clk(clk),
        .reset(reset),
        .MemWrite(EX_MEM_MemWrite),
        .MemRead(EX_MEM_MemRead),
        .address(EX_MEM_alu_result),
        .Write_data(EX_MEM_write_data),
        .MemData_out(mem_read_data_mem)
    );

    // ----------------- MEM/WB Pipeline Register -----------------
    reg        MEM_WB_MemtoReg;
    reg [31:0] MEM_WB_read_data, MEM_WB_alu_result;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            {MEM_WB_MemtoReg, MEM_WB_RegWrite} <= 2'b0;
            MEM_WB_read_data  <= 32'b0;
            MEM_WB_alu_result <= 32'b0;
            MEM_WB_rd         <= 5'b0;
        end
        else begin
            MEM_WB_MemtoReg   <= EX_MEM_MemtoReg;
            MEM_WB_RegWrite   <= EX_MEM_RegWrite;
            MEM_WB_read_data  <= mem_read_data_mem;
            MEM_WB_alu_result <= EX_MEM_alu_result;
            MEM_WB_rd         <= EX_MEM_rd;
        end
    end

    // ================= STAGE 5: WB (Write-Back) =================
    mux2 wb_mux(
        .sel(MEM_WB_MemtoReg),
        .A(MEM_WB_alu_result),
        .B(MEM_WB_read_data),
        .out(wb_write_data)
    );

    // ================= HAZARD & FORWARDING UNITS =================
    forwarding_unit FWD(
        .ID_EX_rs1(ID_EX_rs1),
        .ID_EX_rs2(ID_EX_rs2),
        .EX_MEM_rd(EX_MEM_rd),
        .EX_MEM_RegWrite(EX_MEM_RegWrite),
        .MEM_WB_rd(MEM_WB_rd),
        .MEM_WB_RegWrite(MEM_WB_RegWrite),
        .ForwardA(ForwardA),
        .ForwardB(ForwardB)
    );

    hazard_detection_unit HAZ(
        .ID_EX_MemRead(ID_EX_MemRead),
        .ID_EX_rd(ID_EX_rd),
        .IF_ID_rs1(rs1_id),
        .IF_ID_rs2(rs2_id),
        .branch_taken(branch_taken),
        .pc_write(pc_write),
        .IF_ID_write(IF_ID_write),
        .IF_ID_flush(IF_ID_flush),
        .ID_EX_flush(ID_EX_flush)
    );

    // Debug outputs for waveform observation
    assign debug_pc         = pc_current;
    assign debug_alu_result = alu_result_ex;
    assign debug_wb_data    = wb_write_data;

endmodule
