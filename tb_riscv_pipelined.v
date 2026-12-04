`timescale 1ns / 1ps

module tb_riscv_pipelined;
    reg clk;
    reg reset;
    wire [31:0] debug_pc;
    wire [31:0] debug_alu_result;
    wire [31:0] debug_wb_data;

    riscv_pipelined_top uut (
        .clk(clk),
        .reset(reset),
        .debug_pc(debug_pc),
        .debug_alu_result(debug_alu_result),
        .debug_wb_data(debug_wb_data)
    );

    // 100 MHz clock (10 ns period)
    always #5 clk = ~clk;

    integer i;
    initial begin
        clk   = 0;
        reset = 1;

        // Clear instruction memory
        for (i = 0; i < 64; i = i + 1)
            uut.IMEM.I_Mem[i] = 32'h00000013; // NOP

        // Load RV32I Machine Code Program:
        // 0x00: addi x1, x0, 10      -> x1 = 10
        uut.IMEM.I_Mem[0] = 32'h00A00093;
        // 0x04: addi x2, x0, 20      -> x2 = 20
        uut.IMEM.I_Mem[1] = 32'h01400113;
        // 0x08: add  x3, x1, x2      -> x3 = 30 (Tests EX/MEM & MEM/WB Forwarding!)
        uut.IMEM.I_Mem[2] = 32'h002081B3;
        // 0x0C: sub  x4, x3, x1      -> x4 = 20 (Tests EX/MEM Forwarding of x3!)
        uut.IMEM.I_Mem[3] = 32'h40118233;
        // 0x10: sw   x3, 0(x0)       -> D_Memory[0] = 30
        uut.IMEM.I_Mem[4] = 32'h00302023;
        // 0x14: lw   x5, 0(x0)       -> x5 = 30
        uut.IMEM.I_Mem[5] = 32'h00002283;
        // 0x18: add  x6, x5, x1      -> x6 = 40 (Tests 1-cycle Load-Use Stall!)
        uut.IMEM.I_Mem[6] = 32'h00128333;
        // 0x1C: beq  x2, x4, +8      -> Taken! (20 == 20), jumps to 0x24, flushes 0x20
        uut.IMEM.I_Mem[7] = 32'h00410463;
        // 0x20: addi x7, x0, 99      -> SHOULD BE FLUSHED (x7 must remain 0)
        uut.IMEM.I_Mem[8] = 32'h06300393;
        // 0x24: or   x8, x1, x2      -> x8 = 10 | 20 = 30
        uut.IMEM.I_Mem[9] = 32'h0020E433;

        #12 reset = 0;

        // Wait enough clock cycles for all instructions to finish WB
        #180;

        $display("===== SIMULATION RESULTS =====");
        $display("x1 (expect 10) = %d", uut.RF.Registers[1]);
        $display("x2 (expect 20) = %d", uut.RF.Registers[2]);
        $display("x3 (expect 30) = %d", uut.RF.Registers[3]);
        $display("x4 (expect 20) = %d", uut.RF.Registers[4]);
        $display("x5 (expect 30) = %d", uut.RF.Registers[5]);
        $display("x6 (expect 40) = %d", uut.RF.Registers[6]);
        $display("x7 (expect  0) = %d (Flushed instruction!)", uut.RF.Registers[7]);
        $display("x8 (expect 30) = %d", uut.RF.Registers[8]);
        $display("D_Memory[0]    = %d", uut.DMEM.D_Memory[0]);

        if (uut.RF.Registers[3] == 30 && uut.RF.Registers[6] == 40 &&
            uut.RF.Registers[7] == 0  && uut.RF.Registers[8] == 30)
            $display("STATUS: ALL PIPELINE & HAZARD TESTS PASSED!");
        else
            $display("STATUS: CHECK WAVEFORMS!");

        $finish;
    end
endmodule
