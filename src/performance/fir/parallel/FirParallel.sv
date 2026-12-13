`default_nettype none

// 三/四个连续样本并行，长度1..82。对称中心随活动长度移动，短核从h[0]开始。
// Pair/Product/七级求和/Raw/Magnitude/Quantize共12拍；所有级随输出背压冻结。
module FirParallel #(
    parameter int Lanes = 3,
    /* verilator lint_off UNUSEDPARAM */
    parameter bit DspFirst = 1'b0
    /* verilator lint_on UNUSEDPARAM */
) (
    input  logic                       Clk,
    input  logic                       ResetN,
    input  logic                       SValid,
    output logic                       SReady,
    input  logic [16*Lanes-1:0]         SData,
    input  logic                       SPreview,
    input  logic [Lanes-1:0]            SKeep,
    output logic                       MValid,
    input  logic                       MReady,
    output logic [16*Lanes-1:0]         MData,
    output logic [Lanes-1:0]            MSaturated,
    output logic [Lanes-1:0]            MKeep,
    output logic [31:0]                 MEpoch,
    input  logic                       CoeffValid,
    output logic                       CoeffReady,
    input  logic [5:0]                 CoeffIndex,
    input  logic signed [15:0]         CoeffData,
    input  logic                       CommitValid,
    output logic                       CommitReady,
    output logic                       CommitDone,
    input  logic                       ShiftValid,
    output logic                       ShiftReady,
    input  logic [4:0]                 ShiftData,
    input  logic                       StateClearValid,
    output logic                       StateClearReady,
    output logic                       Busy,
    output logic                       ActiveBank,
    output logic [31:0]                 CoeffEpoch,
    output logic                       CommitPending,
    output logic                       ConfigError,
    input  logic                       ClearStatus,
    input  logic                       TapsValid = 1'b0,
    output logic                       TapsReady,
    input  logic [6:0]                 TapsData = 7'd81,
    output logic [6:0]                 ActiveTaps
);
    localparam int MaxTaps = 82;
    localparam int Terms = 41;
    localparam int Words = MaxTaps+Lanes-1;
    logic signed [15:0] History [0:MaxTaps-2];
    logic signed [15:0] Samples [0:Words-1];
    logic [MaxTaps-2:0] HistoryValid;
    logic [Terms-1:0] PairDouble;
    logic [6:0] PendingTaps, AlignWords;
    logic [16*Words-1:0] Reversed;
    logic [16*(Terms+Lanes-1)-1:0] Aligned;
    logic [11:0] Valid;
    logic [Lanes-1:0] Keep [0:11];
    logic Enable, Accept, Drained, Loading, Initialized, TapsDirty;
    logic [5:0] LoadIndex, ResultIndex;
    logic LoadRead, ReadValid;
    logic signed [15:0] Loaded [0:Lanes-1];
    logic signed [15:0] Coefficients [0:Terms-1];
    logic [4:0] OutputShift;

    assign Enable = !MValid || MReady;
    assign Drained = !(|Valid);
    assign Busy = !Drained || CommitPending;
    assign SReady = Enable && !CommitPending && !CommitValid && !StateClearValid && !TapsValid && !TapsDirty;
    assign Accept = SValid && SReady;
    assign MValid = Valid[11];
    assign MKeep = Keep[11];
    assign CoeffReady = !CommitPending;
    assign CommitReady = !CommitPending;
    assign ShiftReady = !Busy;
    assign StateClearReady = !Busy;
    assign TapsReady = !Busy && !CommitValid;
    assign LoadRead = Loading && LoadIndex < 6'(Terms);

    // 一次长度相关的共享对齐代替每个乘法项各自选择历史；lane只取固定切片。
    for (genvar Index = 0; Index < Words; Index++) begin : GWindow
        if (Index < Lanes) begin : GNew
            assign Samples[Index] = $signed(SData[16*(Lanes-1-Index) +: 16]);
        end else begin : GHistory
            assign Samples[Index] = HistoryValid[Index-Lanes] ? History[Index-Lanes] : 16'sd0;
        end
        assign Reversed[16*Index +: 16] = Samples[Words-1-Index];
    end
    assign Aligned = (16*(Terms+Lanes-1))'(Reversed >> (32'(AlignWords)*32'd16));

    FirCoefficientStore #(.Lanes(Lanes)) UCoefficients (
        .Clk, .ResetN, .Write(CoeffValid && CoeffReady && CoeffIndex < 6'(Terms)),
        .WriteBank(!ActiveBank), .WriteIndex(CoeffIndex), .WriteData(CoeffData),
        .Read(LoadRead), .ReadBank(!ActiveBank), .ReadIndex(LoadIndex),
        .ReadValid, .ResultIndex, .Result(Loaded)
    );
    for (genvar Lane = 0; Lane < Lanes; Lane++) begin : GLane
        logic signed [16:0] Pair [0:Terms-1];
        (* use_dsp = "yes" *) logic signed [32:0] Product [0:Terms-1];
        logic signed [39:0] Raw;
        logic [40:0] Magnitude;
        logic Negative;
        for (genvar Tap = 0; Tap < Terms; Tap++) begin : GProduct
            wire signed [15:0] Near = Samples[Lanes-1-Lane+Tap];
            wire signed [15:0] Far = $signed(Aligned[16*(Tap+Lane) +: 16]);
            always_ff @(posedge Clk) begin
                if (Enable && Accept) begin
                    Pair[Tap] <= 17'(Near)+(PairDouble[Tap] ? 17'(Far) : 17'sd0);
                end
                if (Enable) Product[Tap] <= Pair[Tap]*Coefficients[Tap];
            end
        end
        for (genvar Level = 1; Level <= 7; Level++) begin : GSum
            localparam int Count = (Terms+(1 << Level)-1) >> Level;
            localparam int Previous = (Terms+(1 << (Level-1))-1) >> (Level-1);
            localparam int Width = 33+Level;
            (* use_dsp = (DspFirst && Level == 1) ? "yes" : "no" *) logic signed [Width-1:0] Value [0:Count-1];
            for (genvar Node = 0; Node < Count; Node++) begin : GNode
                if (Level == 1) begin : GFirst
                    always_ff @(posedge Clk) if (Enable) begin
                        if (2*Node+1 < Previous) Value[Node] <= Width'(Product[2*Node])+Width'(Product[2*Node+1]);
                        else Value[Node] <= Width'(Product[2*Node]);
                    end
                end else begin : GNext
                    always_ff @(posedge Clk) if (Enable) begin
                        if (2*Node+1 < Previous) Value[Node] <= Width'(GSum[Level-1].Value[2*Node])+Width'(GSum[Level-1].Value[2*Node+1]);
                        else Value[Node] <= Width'(GSum[Level-1].Value[2*Node]);
                    end
                end
            end
        end
        always_ff @(posedge Clk) if (Enable) begin
            Raw <= GSum[7].Value[0];
            Magnitude <= Raw < 0 ? $unsigned(-41'(Raw)) : {1'b0,Raw};
            Negative <= Raw[39];
        end
        always_ff @(posedge Clk or negedge ResetN) begin
            if (!ResetN) begin MData[16*Lane +: 16] <= 0; MSaturated[Lane] <= 0; end
            else if (Enable && Valid[10])
                {MSaturated[Lane],MData[16*Lane +: 16]} <= Initialized ? Quantize(Magnitude,Negative,OutputShift) : 17'd0;
        end
    end
    function automatic logic [16:0] Quantize(input logic [40:0] Value, input logic Sign, input logic [4:0] Shift);
        logic [40:0] Rounded;
        logic Saturated;
        logic signed [15:0] Sample;
        Rounded = Shift == 0 ? Value : (Value+(41'd1 << (Shift-1'b1))) >> Shift;
        Saturated = Sign ? Rounded > 41'd32768 : Rounded > 41'd32767;
        Sample = Saturated ? (Sign ? 16'sh8000 : 16'sh7fff) : Sign ? -$signed(Rounded[15:0]) : $signed(Rounded[15:0]);
        return {Saturated,Sample};
    endfunction
    always_ff @(posedge Clk) begin
        if (Accept && !SPreview)
            for (int Index = 0; Index < MaxTaps-1; Index++)
                if (Index < Lanes) History[Index] <= $signed(SData[16*(Lanes-1-Index) +: 16]);
                else History[Index] <= History[Index-Lanes];
        if (ReadValid) Coefficients[ResultIndex] <= 2*int'(ResultIndex) < int'(PendingTaps) ? Loaded[0] : 16'sd0;
    end
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Valid <= 0; HistoryValid <= 0; AlignWords <= 1;
            PairDouble <= {1'b0,{40{1'b1}}};
            for (int Index = 0; Index < 12; Index++) Keep[Index] <= 0;
            PendingTaps <= 81; ActiveTaps <= 81; OutputShift <= 15;
            ActiveBank <= 0; CoeffEpoch <= 0; CommitPending <= 0; CommitDone <= 0;
            Loading <= 0; LoadIndex <= 0; Initialized <= 0; TapsDirty <= 0; ConfigError <= 0; MEpoch <= 0;
        end else begin
            CommitDone <= 0;
            if (Enable) begin
                Valid <= {Valid[10:0],Accept};
                Keep[0] <= SKeep;
                for (int Index = 1; Index < 12; Index++) Keep[Index] <= Keep[Index-1];
                if (Valid[10]) MEpoch <= CoeffEpoch;
            end
            if (Accept && !SPreview) HistoryValid <= (HistoryValid << Lanes) | (MaxTaps-1)'((1 << Lanes)-1);
            if (ClearStatus) ConfigError <= 0;
            if (CoeffValid && CoeffReady && CoeffIndex >= 6'(Terms)) ConfigError <= 1;
            if (TapsValid && TapsReady) begin
                if (TapsData == 0 || TapsData > 82) ConfigError <= 1;
                else begin PendingTaps <= TapsData; TapsDirty <= 1; end
            end
            if (ShiftValid && ShiftReady) OutputShift <= ShiftData;
            if (StateClearValid && StateClearReady) HistoryValid <= 0;
            if (CommitValid && CommitReady) CommitPending <= 1;
            if (CommitPending && Drained && !Loading) begin Loading <= 1; LoadIndex <= 0; end
            if (LoadRead) LoadIndex <= LoadIndex+1'b1;
            if (ReadValid && ResultIndex == 6'(Terms-1)) begin
                Loading <= 0; CommitPending <= 0; CommitDone <= 1; Initialized <= 1;
                ActiveBank <= ~ActiveBank; CoeffEpoch <= CoeffEpoch+1'b1;
                ActiveTaps <= PendingTaps;
                AlignWords <= 7'(MaxTaps)-PendingTaps;
                for (int Tap = 0; Tap < Terms; Tap++) PairDouble[Tap] <= 2*Tap+1 < int'(PendingTaps);
                if (TapsDirty) HistoryValid <= 0;
                TapsDirty <= 0;
            end
        end
    end
endmodule
`default_nettype wire
