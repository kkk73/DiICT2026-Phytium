`default_nettype none

// 标量接口连接三路核；末组预览不推进历史，随后补满该组时跳过已输出的前缀。
module FirScalar #(
    parameter bit EnablePerfCounters = 1'b1
) (
    input  logic                    Clk,
    input  logic                    ResetN,
    input  logic                    SValid,
    output logic                    SReady,
    input  logic signed [15:0]      SData,
    input  logic                    SLast,
    output logic                    MValid,
    input  logic                    MReady,
    output logic signed [15:0]      MData,
    output logic [31:0]             MEpoch,
    input  logic                    CoeffValid,
    output logic                    CoeffReady,
    input  logic [5:0]              CoeffIndex,
    input  logic signed [15:0]      CoeffData,
    input  logic                    CommitValid,
    output logic                    CommitReady,
    output logic                    CommitDone,
    input  logic                    ShiftValid,
    output logic                    ShiftReady,
    input  logic [4:0]              ShiftData,
    input  logic                    StateClearValid,
    output logic                    StateClearReady,
    output logic                    Busy,
    output logic                    ActiveBank,
    output logic [31:0]             CoeffEpoch,
    output logic                    CommitPending,
    output logic                    ConfigError,
    input  logic                    ClearStatus,
    output logic [31:0]             AcceptedCount,
    output logic [31:0]             ProducedCount,
    output logic [31:0]             ActiveCycles,
    output logic [31:0]             OutputStallCycles,
    output logic [31:0]             SaturationCount,
    input  logic                    TapsValid = 1'b0,
    input  logic [6:0]              TapsData = 7'd81,
    output logic                    TapsReady,
    output logic [6:0]              ActiveTaps
);
    logic [1:0] Buffered, Prefix;
    logic [15:0] First, Second;
    logic Pending, PendingPreview;
    logic [47:0] PendingData;
    logic [2:0] PendingKeep;
    logic CoreSReady, CoreMValid, CoreMReady;
    logic [47:0] CoreData;
    logic [31:0] CoreEpoch;
    logic [2:0] CoreKeep;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [2:0] CoreSaturated;
    /* verilator lint_on UNUSEDSIGNAL */
    logic CoreCommitReady, CoreShiftReady, CoreClearReady, CoreBusy, CoreTapsReady;
    logic FifoReady, FifoValid, FifoPop;
    logic [2:0] FifoLevel;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [85:0] FifoData;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [2:0] Consumed, Remaining, Selected;
    logic [1:0] OutputIndex;
    logic ControlsIdle, ClearIdle, Accept, Produce, FormBlock;

    assign FormBlock = Buffered == 2 || SLast;
    assign TapsReady = ControlsIdle && CoreTapsReady;
    assign SReady = !TapsValid && !CommitValid && !StateClearValid &&
                    (!FormBlock || !Pending || CoreSReady);
    assign Accept = SValid && SReady;
    assign Produce = MValid && MReady;
    assign ControlsIdle = !Pending && Buffered == Prefix && FifoLevel == 0;
    assign ClearIdle = !Pending && FifoLevel == 0;
    assign CommitReady = ControlsIdle && CoreCommitReady;
    assign ShiftReady = ControlsIdle && CoreShiftReady;
    assign StateClearReady = ClearIdle && CoreClearReady;
    assign Busy = CoreBusy || Pending || FifoValid || Buffered != Prefix;

    always_comb begin
        Remaining = FifoData[85:83] & ~Consumed;
        if (Remaining[0]) begin OutputIndex = 0; Selected = 3'b001; end
        else if (Remaining[1]) begin OutputIndex = 1; Selected = 3'b010; end
        else begin OutputIndex = 2; Selected = 3'b100; end
        MValid = FifoValid;
        MData = $signed(FifoData[16*OutputIndex +: 16]);
        MEpoch = FifoData[79:48];
        FifoPop = MReady && Remaining == Selected;
    end
    ReadyValidFifo #(.DataWidth(86), .Depth(4)) UOutput (
        .Clk(Clk), .ResetN(ResetN),
        .SValid(CoreMValid), .SReady(FifoReady),
        .SData({CoreKeep,CoreSaturated,CoreEpoch,CoreData}),
        .MValid(FifoValid), .MReady(FifoPop), .MData(FifoData), .Level(FifoLevel)
    );
    assign CoreMReady = FifoReady;
    FirParallel #(.Lanes(3), .DspFirst(1'b1)) UCore (
        .Clk(Clk), .ResetN(ResetN),
        .SValid(Pending), .SReady(CoreSReady), .SData(PendingData),
        .SPreview(PendingPreview), .SKeep(PendingKeep),
        .MValid(CoreMValid), .MReady(CoreMReady), .MData(CoreData),
        .MKeep(CoreKeep), .MSaturated(CoreSaturated), .MEpoch(CoreEpoch),
        .CoeffValid(CoeffValid), .CoeffReady(CoeffReady), .CoeffIndex(CoeffIndex), .CoeffData(CoeffData),
        .CommitValid(CommitValid && ControlsIdle), .CommitReady(CoreCommitReady), .CommitDone(CommitDone),
        .ShiftValid(ShiftValid && ControlsIdle), .ShiftReady(CoreShiftReady), .ShiftData(ShiftData),
        .StateClearValid(StateClearValid && ClearIdle), .StateClearReady(CoreClearReady),
        .Busy(CoreBusy), .ActiveBank(ActiveBank), .CoeffEpoch(CoeffEpoch),
        .CommitPending(CommitPending), .ConfigError(ConfigError), .ClearStatus(ClearStatus),
        .TapsValid(TapsValid && ControlsIdle), .TapsReady(CoreTapsReady), .TapsData(TapsData), .ActiveTaps(ActiveTaps)
    );

    generate if (EnablePerfCounters) begin : GPerfCounter
        FirPerfCounter UPerfCounter (
            .Clk(Clk), .ResetN(ResetN), .ClearStatus(ClearStatus),
            .AcceptedEvent(Accept), .ProducedEvent(Produce), .ActiveEvent(Busy),
            .OutputStallEvent(MValid && !MReady),
            .SaturationEvent(Produce && FifoData[7'd80+7'(OutputIndex)]),
            .AcceptedCount(AcceptedCount), .ProducedCount(ProducedCount),
            .ActiveCycles(ActiveCycles), .OutputStallCycles(OutputStallCycles), .SaturationCount(SaturationCount)
        );
    end else begin : GPerfOff
        assign AcceptedCount = 0; assign ProducedCount = 0; assign ActiveCycles = 0;
        assign OutputStallCycles = 0; assign SaturationCount = 0;
    end endgenerate

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Buffered <= 0; Prefix <= 0; First <= 0; Second <= 0;
            Pending <= 0; PendingData <= 0; PendingKeep <= 0; PendingPreview <= 0;
            Consumed <= 0;
        end else begin
            if (TapsValid && TapsReady) begin Buffered <= 0; Prefix <= 0; end
            if (Pending && CoreSReady) Pending <= 0;
            if (Produce) Consumed <= FifoPop ? 3'd0 : Consumed | Selected;
            if (StateClearValid && StateClearReady) begin
                Buffered <= 0; Prefix <= 0; Pending <= 0; Consumed <= 0;
            end else if (Accept) begin
                if (Buffered == 0) First <= SData;
                else if (Buffered == 1) Second <= SData;
                if (FormBlock) begin
                    Pending <= 1;
                    PendingPreview <= Buffered != 2;
                    case (Buffered)
                        0: PendingData <= {32'd0,SData};
                        1: PendingData <= {16'd0,SData,First};
                        default: PendingData <= {SData,Second,First};
                    endcase
                    PendingKeep <= (Buffered == 0 ? 3'b001 : Buffered == 1 ? 3'b011 : 3'b111) &
                                   (Prefix == 0 ? 3'b111 : Prefix == 1 ? 3'b110 : 3'b100);
                    if (Buffered == 2) begin Buffered <= 0; Prefix <= 0; end
                    else begin Buffered <= Buffered+1'b1; Prefix <= Buffered+1'b1; end
                end else Buffered <= Buffered+1'b1;
            end else if (!SValid && !Pending && Buffered != Prefix &&
                         !CommitValid && !StateClearValid) begin
                // DMA暂停或错误后也排出实际样本，避免等下一块输入才完成当前输出。
                Pending <= 1; PendingPreview <= 1; Prefix <= Buffered;
                PendingData <= Buffered == 1 ? {32'd0,First} : {16'd0,Second,First};
                PendingKeep <= (Buffered == 1 ? 3'b001 : 3'b011) &
                               (Prefix == 0 ? 3'b111 : 3'b110);
            end
        end
    end
endmodule
`default_nettype wire
