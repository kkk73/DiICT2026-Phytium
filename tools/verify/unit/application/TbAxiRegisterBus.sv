`timescale 1ns/1ps
`default_nettype none
module TbAxiRegisterBus;
    logic Clk = 0, ResetN = 0;
    always #5 Clk = !Clk;
    `include "tools/verify/unit/application/AxiRegisterSignals.svh"
    logic WriteValid, WriteError, ReadError;
    logic [15:0] WriteAddr, ReadAddr;
    logic [31:0] WriteData, ReadData;
    int Commits = 0;
    assign WriteError = WriteAddr == 16'h0040;
    assign ReadError = ReadAddr == 16'h0040;
    assign ReadData = {16'habcd, ReadAddr};
    AxiRegisterBus Dut (.*);
    `include "tools/verify/unit/application/AxiRegisterTasks.svh"
    always @(posedge Clk) if (WriteValid && !WriteError) begin
        if (WriteData != 32'h12345678) $fatal(1, "AXI write data mismatch");
        Commits++;
    end
    initial begin
        logic [31:0] Value;
        repeat (5) @(negedge Clk); ResetN = 1;
        WriteReg(0, 32'h12345678);
        WriteReg(16'h0040, 0, 2'b10);
        WriteReg(16'h0001, 0, 2'b10);
        ReadReg(16'h0020, Value);
        if (Value != 32'habcd0020) $fatal(1, "AXI read snapshot mismatch");
        ReadReg(16'h0040, Value, 2'b10);
        ReadReg(16'h0001, Value, 2'b10);
        // 最大不支持读 burst：每拍返回错误，最后一拍才给 RLAST。
        @(negedge Clk);
        SArAddr = 32'h40020000; SArSize = 2; SArBurst = 1; SArLen = 255; SArValid = 1;
        do @(posedge Clk); while (!SArReady);
        @(negedge Clk); SArValid = 0;
        for (int Beat = 0; Beat < 256; Beat++) begin
            SRReady = 0;
            repeat (2) @(negedge Clk);
            if (!SRValid || SRData != 0 || SRResp != 2 || SRLast != (Beat == 255))
                $fatal(1, "Rejected read burst beat %0d malformed", Beat);
            SRReady = 1;
            @(negedge Clk);
        end
        SRReady = 0;
        // 不支持写 burst：排空所有 W，不产生寄存器写使能。
        SAwAddr = 32'h40020000; SAwSize = 2; SAwBurst = 1; SAwLen = 3; SAwValid = 1;
        do @(posedge Clk); while (!SAwReady);
        @(negedge Clk); SAwValid = 0;
        for (int Beat = 0; Beat < 4; Beat++) begin
            SWValid = 1; SWLast = Beat == 3; SWData = 0;
            do @(posedge Clk); while (!SWReady);
            @(negedge Clk);
        end
        SWValid = 0;
        wait (SBValid);
        if (SBResp != 2) $fatal(1, "Rejected write burst response");
        SBReady = 1; @(negedge Clk); SBReady = 0;
        WriteReg(0, 32'h12345678);
        if (Commits != 2) $fatal(1, "Invalid transaction changed register state");
        $display("PASS AXI_REGISTER_BUS independent AW/W, held R/B, invalid offsets, 256-beat error reads and write drain");
        $finish;
    end
    initial begin #100000; $fatal(1, "AXI register bus timeout"); end
endmodule
`default_nettype wire
