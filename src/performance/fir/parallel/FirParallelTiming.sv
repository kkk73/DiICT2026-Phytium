`default_nettype none

// 仅用于独立布线测量：所有驱动和观察都经过本时钟寄存器。
// Stimulus/Observation是测试夹具，不是SoC流接口或AXI适配器。
module FirParallelTiming #(
    parameter int Lanes = 3,
    parameter bit DspFirst = 1'b0
) (
    input  logic                       Clk,
    input  logic                       ResetN,
    input  logic [16*Lanes+41:0]       Stimulus,
    output logic [17*Lanes+82:0]       Observation
);
    logic TapsValid, TapsReady;
    logic [6:0] TapsData, ActiveTaps;
    logic [16*Lanes+41:0] InputRegister;
    logic SValid, SReady, MValid, MReady;
    logic [16*Lanes-1:0] SData, MData;
    logic [Lanes-1:0] MSaturated;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [Lanes-1:0] MKeep;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] MEpoch;
    logic CoeffValid, CoeffReady;
    logic [5:0] CoeffIndex;
    logic signed [15:0] CoeffData;
    logic CommitValid, CommitReady, CommitDone;
    logic ShiftValid, ShiftReady;
    logic [4:0] ShiftData;
    logic StateClearValid, StateClearReady;
    logic Busy, ActiveBank, CommitPending, ConfigError, ClearStatus;
    logic [31:0] CoeffEpoch;

    always_ff @(posedge Clk) begin
        InputRegister <= Stimulus;
        Observation <= {TapsReady,ActiveTaps,SReady,MValid,MData,MSaturated,MEpoch,CoeffReady,CommitReady,
                        CommitDone,ShiftReady,StateClearReady,Busy,ActiveBank,
                        CoeffEpoch,CommitPending,ConfigError};
    end
    assign {TapsValid,TapsData,SValid,SData,MReady,CoeffValid,CoeffIndex,CoeffData,CommitValid,
            ShiftValid,ShiftData,StateClearValid,ClearStatus} = InputRegister;

    if (Lanes == 2) begin : GTwo
        assign TapsReady = 0;
        assign ActiveTaps = 81;
        FirFfa2 UCore (
            .SData0(SData[15:0]), .SData1(SData[31:16]),
            .MData0(MData[15:0]), .MData1(MData[31:16]),
            .MSaturated0(MSaturated[0]), .MSaturated1(MSaturated[1]), .*
        );
    end else begin : GMany
        FirParallel #(.Lanes(Lanes), .DspFirst(DspFirst)) UCore (.SPreview(1'b0), .SKeep({Lanes{1'b1}}), .*);
    end
endmodule
`default_nettype wire
