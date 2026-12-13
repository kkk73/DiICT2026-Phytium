`timescale 1ns/1ps
`default_nettype none
`include "tools/verify/unit/application/AdcModel.svh"
module TbAdcReader;
    logic Clk = 0, ResetN = 0, Run = 0, ClearStatus = 0;
    always #(125.0/18.0) Clk = !Clk; // 72 MHz
    logic [15:0] AdcData;
    logic AdcBusy, AdcFirst, AdcCsN, AdcReadN, AdcConvst, AdcReset, MValid, MReady = 1, Busy;
    logic signed [15:0] Samples [0:7];
    logic [31:0] FrameId;
    logic [2:0] Error;
    logic SuppressBusy = 0, WrongFirst = 0;
    int Received = 0;
    AdcReader Dut (.*);
    // 时钟约13.889 ns，模型再延迟数据10 ns、标志9 ns，共约24/23 ns。
    AdcModel #(.SquareMode(1), .DataDelayNs(10.0), .FirstDelayNs(9.0)) Model (
        .Clk, .ResetN, .Convst(AdcConvst), .AdcReset,
        .CsN(AdcCsN), .ReadN(AdcReadN), .SuppressBusy, .WrongFirst,
        .Busy(AdcBusy), .Data(AdcData), .First(AdcFirst));
    always @(posedge Clk) begin
        if (ResetN && MValid && MReady) begin
            for (int Lane = 0; Lane < 8; Lane++)
                if (Samples[Lane] !== $signed(Lane == 0 ? ((int'(FrameId)/50)%2 == 0 ? 16'd10813 : 16'd0) : 16'(-Lane*600)))
                    $fatal(1, "ADC channel order/data mismatch frame=%0d lane=%0d", FrameId, Lane);
            Received++;
        end
    end
    task automatic Restart;
        @(negedge Clk); Run = 0;
        wait (!Busy);
        @(negedge Clk); ClearStatus = 1;
        @(negedge Clk); ClearStatus = 0;
        if (Error != 0) $fatal(1, "ADC clear failed");
        Run = 1;
    endtask
    initial begin
        repeat (5) @(negedge Clk);
        ResetN = 1;
        repeat (30) @(negedge Clk);
        Run = 1;
        wait (Received == 1024);
        if (Error != 0) $fatal(1, "ADC normal stream error %b", Error);
        $display("PASS ADC_SQUARE groups=1024 channel=V1 frequency_hz=2000 codes=0/10813 data_delay_ns=24 first_delay_ns=23");
        @(negedge Clk); MReady = 0;
        wait (Error[0]);
        repeat (1000) @(negedge Clk);
        if (!MValid) $fatal(1, "ADC discarded blocked group");
        MReady = 1;
        Restart();
        @(negedge Clk); SuppressBusy = 1;
        wait (Error[1]);
        @(negedge Clk); SuppressBusy = 0;
        Restart();
        @(negedge Clk); WrongFirst = 1;
        wait (Error[2]);
        @(negedge Clk); Run = 0;
        wait (!Busy);
        $display("PASS ADC_READER groups=%0d ordered data, full-buffer stop, BUSY timeout, first-channel check", Received);
        $finish;
    end
    initial begin
        #20000000;
        $fatal(1, "ADC test timeout");
    end
endmodule
`default_nettype wire
