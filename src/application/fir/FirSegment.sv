`default_nettype none

// 分段计算单元只保留本次任务的操作数，不保存通道历史或环形指针。
// 同步缓冲每拍装入固定四字组。短段提前完成后保持结果，等待其余段。
module FirSegment #(
    parameter int unsigned TapCount = 10
) (
    input  logic                     Clk,
    input  logic                     ResetN,
    input  logic                     LoadValid,
    input  logic [5:0]               LoadIndex,
    input  logic signed [15:0]       LoadSamples [0:3],
    input  logic signed [15:0]       LoadCoefficients [0:3],
    input  logic                     SValid,
    output logic                     SReady,
    input  logic                     SActive,
    output logic                     MValid,
    input  logic                     MReady,
    output logic signed [39:0]       MData,
    output logic                     Busy
);
    logic signed [15:0] Samples [0:TapCount-1], Coefficients [0:TapCount-1];

    // 窗口不复位。活动任务必须先装满；非活动任务由FirMath输出零。
    for (genvar Tap = 0; Tap < TapCount; Tap++) begin : GWindow
        always_ff @(posedge Clk) begin
            if (LoadValid && LoadIndex == 6'(4*(Tap/4))) begin
                Samples[Tap] <= LoadSamples[Tap%4];
                Coefficients[Tap] <= LoadCoefficients[Tap%4];
            end
        end
    end
    FirMath #(.TapCount(TapCount), .Stages(1+$clog2(TapCount))) UMath (
        .Clk, .ResetN, .SValid, .SReady, .SActive, .Samples, .Coefficients,
        .MValid, .MReady, .MData, .Busy
    );
`ifndef SYNTHESIS
    always @(posedge Clk) begin
        if (LoadValid)
            assert (LoadIndex[1:0] == 0 && int'(LoadIndex) < TapCount)
                else $fatal(1, "FIR window load must select an aligned four-word group");
    end
`endif
endmodule

`default_nettype wire
