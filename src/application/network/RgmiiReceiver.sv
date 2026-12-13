`default_nettype none

// PHY提供的RX时钟采样两沿，IDDR和前仿模型均输出同一字节及RX_ER。
module RgmiiReceiver (
    input  logic       RefClk,
    input  logic       RefResetN,
    output logic       DelayReady,
    input  logic       Clk,
    input  logic       ResetN,
    input  logic       RxControl,
    input  logic [3:0] RxData,
    output logic       MValid,
    output logic       MError,
    output logic [7:0] MData
);
    logic [4:0] Rising, Falling;
    logic [5:0] CalibrationCount;
    // 200 MHz稳定后仍保持315 ns复位，超过IDELAYCTRL要求的50 ns。
    always_ff @(posedge RefClk or negedge RefResetN) begin
        if (!RefResetN) CalibrationCount <= 0;
        else if (!(&CalibrationCount)) CalibrationCount <= CalibrationCount + 1'b1;
    end
    wire CalibrationReset = !(&CalibrationCount);
`ifdef DIICT_FPGA_XILINX
    wire [4:0] Pins = {RxControl, RxData};
`endif
`ifdef DIICT_FPGA_XILINX
    (* IODELAY_GROUP = "AppRxDelay" *) IDELAYCTRL UDelayControl (
        .REFCLK(RefClk), .RST(CalibrationReset), .RDY(DelayReady)
    );
    for (genvar Bit = 0; Bit < 5; Bit++) begin : GInput
        wire DelayedPin;
        // 本板参考工程的数据/控制线固定16 tap，时钟保持PHY提供的相位。
        (* IODELAY_GROUP = "AppRxDelay" *) IDELAYE2 #(
            .DELAY_SRC("IDATAIN"), .IDELAY_TYPE("FIXED"), .IDELAY_VALUE(16),
            .HIGH_PERFORMANCE_MODE("TRUE"), .REFCLK_FREQUENCY(200.0), .SIGNAL_PATTERN("DATA")
        ) UDelay (
            .C(RefClk), .CE(1'b0), .CINVCTRL(1'b0), .INC(1'b0), .LD(1'b0), .LDPIPEEN(1'b0),
            .REGRST(1'b0), .CNTVALUEIN(5'd0), .IDATAIN(Pins[Bit]), .DATAIN(1'b0),
            .DATAOUT(DelayedPin), .CNTVALUEOUT()
        );
        IDDR #(.DDR_CLK_EDGE("SAME_EDGE_PIPELINED"), .SRTYPE("ASYNC")) UInput (
            .C(Clk), .CE(1'b1), .D(DelayedPin), .R(!ResetN), .S(1'b0),
            .Q1(Rising[Bit]), .Q2(Falling[Bit])
        );
    end
`else
    logic [4:0] RiseHold, FallHold;
    assign DelayReady = !CalibrationReset;
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            RiseHold <= 0;
            Rising <= 0;
            Falling <= 0;
        end else begin
            RiseHold <= {RxControl, RxData};
            Rising <= RiseHold;
            Falling <= FallHold;
        end
    end
    always_ff @(negedge Clk or negedge ResetN) begin
        if (!ResetN) FallHold <= 0;
        else FallHold <= {RxControl, RxData};
    end
`endif
    assign MValid = Rising[4];
    assign MError = Rising[4] ^ Falling[4];
    assign MData = {Falling[3:0], Rising[3:0]};
endmodule
`default_nettype wire
