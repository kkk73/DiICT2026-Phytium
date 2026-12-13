`default_nettype none

// 7 系列原语集中在此处；仿真使用相同的双沿字节拆分。
module RgmiiTransmitter (
    input  logic              Clk,
    input  logic              ClockShift,
    input  logic              ResetN,
    input  logic              SValid,
    input  logic        [7:0] SData,
    output logic              TxClk,
    output logic              TxControl,
    output logic        [3:0] TxData
);
`ifdef DIICT_FPGA_XILINX

    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .SRTYPE("ASYNC")) UClock (
        .C(ClockShift),
        .CE(1'b1),
        .D1(1'b1),
        .D2(1'b0),
        .R(!ResetN),
        .S(1'b0),
        .Q(TxClk)
    );

    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .SRTYPE("ASYNC")) UControl (
        .C(Clk),
        .CE(1'b1),
        .D1(SValid),
        .D2(SValid),
        .R(!ResetN),
        .S(1'b0),
        .Q(TxControl)
    );
    for (genvar Bit = 0; Bit < 4; Bit++) begin : GData
        ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .SRTYPE("ASYNC")) UData (
            .C(Clk),
            .CE(1'b1),
            .D1(SData[Bit]),
            .D2(SData[Bit+4]),
            .R(!ResetN),
            .S(1'b0),
            .Q(TxData[Bit])
        );
    end
`else
    logic [3:0] HighData;
    logic HighValid;

    assign TxClk = ClockShift && ResetN;

    always @(posedge Clk or negedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            TxData <= 0;
            TxControl <= 1'b0;
            HighData <= 0;
            HighValid <= 1'b0;
        end else if (Clk) begin
            TxData <= SData[3:0];
            TxControl <= SValid;
            HighData <= SData[7:4];
            HighValid <= SValid;
        end else begin
            TxData <= HighData;
            TxControl <= HighValid;
        end
    end
`endif

endmodule

`default_nettype wire
