`timescale 1ns/1ps
`default_nettype none
module TbRgmiiTransmitter;
    logic Clk = 0, ClockShift = 0, ResetN = 0;
    always #4 Clk = !Clk;
    initial begin #2; forever #4 ClockShift = !ClockShift; end
    logic SValid = 0;
    logic [7:0] SData = 0;
    logic TxClk, TxControl;
    logic [3:0] TxData;
    logic [7:0] ExpectedData;
    logic ExpectedValid;
    int Checked = 0;
    RgmiiTransmitter Dut (.*);
    always @(posedge Clk) begin
        ExpectedData = SData;
        ExpectedValid = SValid;
    end
    always @(posedge ClockShift) begin
        #0.001;
        if (ResetN && (TxControl !== ExpectedValid || (ExpectedValid && TxData !== ExpectedData[3:0])))
            $fatal(1, "RGMII rising-edge nibble mismatch");
    end
    always @(negedge ClockShift) begin
        #0.001;
        if (ResetN) begin
            if (TxControl !== ExpectedValid || (ExpectedValid && TxData !== ExpectedData[7:4]))
                $fatal(1, "RGMII falling-edge nibble mismatch");
            if (ExpectedValid) Checked++;
        end
    end
    initial begin
        repeat (5) @(negedge Clk); ResetN = 1;
        for (int Byte = 0; Byte < 256; Byte++) begin
            @(negedge Clk); SValid = 1; SData = 8'(Byte);
        end
        @(negedge Clk); SValid = 0;
        repeat (5) @(negedge Clk);
        if (Checked != 256 || TxClk !== ClockShift) $fatal(1, "Incomplete RGMII check %0d", Checked);
        $display("PASS RGMII_TRANSMITTER bytes=256 both clock edges and control encoding");
        $finish;
    end
endmodule
`default_nettype wire
