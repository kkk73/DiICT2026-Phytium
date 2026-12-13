`default_nettype none

// Two complete sampling groups may be resident. Samples are issued on
// consecutive clocks; results return independently using bank/channel tags.
// Run stops new groups only: previously accepted groups always finish.
module FirScheduler (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           Run,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic signed [15:0]             Samples [0:7],
    input  logic        [31:0]             SFrameId,
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [15:0]             Results [0:7],
    output logic        [7:0]              MChannels,
    output logic        [7:0]              MSaturated,
    output logic        [31:0]             MFrameId,
    input  logic                           ChannelValid,
    output logic                           ChannelReady,
    input  logic        [2:0]              ChannelIndex,
    input  logic                           ChannelEnable,
    input  logic        [4:0]              ChannelSegments,
    input  logic                           CoeffValid,
    output logic                           CoeffReady,
    input  logic        [2:0]              CoeffChannel,
    input  logic        [2:0]              CoeffSegment,
    input  logic        [5:0]              CoeffIndex,
    input  logic signed [15:0]             CoeffData,
    input  logic                           StateClearValid,
    output logic                           StateClearReady,
    input  logic        [2:0]              StateClearChannel,
    input  logic                           ClearStatus,
    output logic                           Configured,
    output logic                           ConfigError,
    output logic                           Busy
);
    logic [4:0]              Masks [0:7];
    logic [7:0]              EnabledChannels, PoolConfigured;
    logic [1:0]              Occupied, Issued;
    logic [7:0]              BankChannels [0:1], Pending [0:1], Received [0:1], Saturated [0:1];
    logic signed [15:0]      InputData [0:1][0:7], OutputData [0:1][0:7];
    logic [31:0]             FrameId [0:1];
    logic                    WriteBank, IssueBank, OutputBank;
    logic                    InputFire, OutputFire, IssueFire, ReturnFire;
    logic                    PoolRun, PoolSValid, PoolSReady, PoolMValid, PoolBusy;
    logic [2:0]              IssueChannel, ReturnChannel;
    logic                    ReturnBank;
    logic signed [15:0]      ReturnData;
    logic                    ReturnSaturated;
    logic                    ConfigAllowed, MaskLegal, ChannelFire, MaskChange;
    logic                    PoolCoeffReady, PoolClearValid, PoolClearReady, PoolError, MaskError;
    logic [2:0]              PoolClearChannel;

    assign Busy = (|Occupied) || PoolBusy;
    assign ConfigAllowed = !Run && !Busy;
    assign Configured = EnabledChannels != 0 &&
                        (PoolConfigured & EnabledChannels) == EnabledChannels;
    assign ConfigError = MaskError || PoolError;
    assign SReady = Run && Configured && !Occupied[WriteBank];
    assign InputFire = SValid && SReady;
    assign MValid = Occupied[OutputBank] && Issued[OutputBank] &&
                    Received[OutputBank] == BankChannels[OutputBank];
    assign OutputFire = MValid && MReady;
    assign MChannels = BankChannels[OutputBank];
    assign MFrameId = FrameId[OutputBank];
    assign MSaturated = Saturated[OutputBank] & BankChannels[OutputBank];
    for (genvar Channel = 0; Channel < 8; Channel++) begin : GResults
        assign Results[Channel] = BankChannels[OutputBank][Channel] ? OutputData[OutputBank][Channel] : 16'sd0;
    end

    // Lowest pending enabled channel wins. Removing it after each handshake
    // makes enabled channels consecutive, including when some are disabled.
    always_comb begin
        IssueChannel = 3'd0;
        for (int Channel = 7; Channel >= 0; Channel--) begin
            if (Pending[IssueBank][Channel])
                IssueChannel = 3'(Channel);
        end
    end
    assign PoolRun = Run || Busy;
    assign PoolSValid = Occupied[IssueBank] && !Issued[IssueBank];
    assign IssueFire = PoolSValid && PoolSReady;
    assign ReturnFire = PoolMValid;

    // Configuration is applied only when all accepted groups have left.
    // Explicit clear > channel setup > coefficient write. A changed segment
    // layout clears this channel's histories automatically; coefficients stay.
    assign MaskLegal = (!ChannelEnable || ChannelSegments != 0) &&
                       !(ChannelIndex[2] && (|ChannelSegments[4:3]));
    assign ChannelReady = ConfigAllowed && !StateClearValid;
    assign ChannelFire = ChannelValid && ChannelReady && MaskLegal;
    assign MaskChange = ChannelFire && Masks[ChannelIndex] != ChannelSegments;
    assign PoolClearValid = ConfigAllowed && (StateClearValid || MaskChange);
    assign PoolClearChannel = StateClearValid ? StateClearChannel : ChannelIndex;
    assign StateClearReady = ConfigAllowed && PoolClearReady;
    assign CoeffReady = ConfigAllowed && !ChannelValid && !StateClearValid && PoolCoeffReady;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            EnabledChannels <= '0;
            MaskError <= 1'b0;
            for (int Channel = 0; Channel < 8; Channel++)
                Masks[Channel] <= '0;
        end else begin
            if (ClearStatus)
                MaskError <= 1'b0;
            if (ChannelValid && ChannelReady) begin
                if (MaskLegal) begin
                    EnabledChannels[ChannelIndex] <= ChannelEnable;
                    Masks[ChannelIndex] <= ChannelSegments;
                end else begin
                    MaskError <= 1'b1;
                end
            end
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Occupied <= '0;
            Issued <= '0;
            WriteBank <= 1'b0;
            IssueBank <= 1'b0;
            OutputBank <= 1'b0;
            for (int Bank = 0; Bank < 2; Bank++) begin
                BankChannels[Bank] <= '0;
                Pending[Bank] <= '0;
                Received[Bank] <= '0;
                Saturated[Bank] <= '0;
            end
        end else begin
            if (InputFire) begin
                Occupied[WriteBank] <= 1'b1;
                Issued[WriteBank] <= 1'b0;
                BankChannels[WriteBank] <= EnabledChannels;
                Pending[WriteBank] <= EnabledChannels;
                Received[WriteBank] <= '0;
                Saturated[WriteBank] <= '0;
                WriteBank <= !WriteBank;
            end
            if (IssueFire) begin
                Pending[IssueBank][IssueChannel] <= 1'b0;
                if ((Pending[IssueBank] & ~(8'b1 << IssueChannel)) == 0) begin
                    Issued[IssueBank] <= 1'b1;
                    IssueBank <= !IssueBank;
                end
            end
            if (ReturnFire) begin
                Received[ReturnBank][ReturnChannel] <= 1'b1;
                Saturated[ReturnBank][ReturnChannel] <= ReturnSaturated;
            end
            if (OutputFire) begin
                Occupied[OutputBank] <= 1'b0;
                OutputBank <= !OutputBank;
            end
        end
    end

    always_ff @(posedge Clk) begin
        if (InputFire) begin
            FrameId[WriteBank] <= SFrameId;
            for (int Channel = 0; Channel < 8; Channel++)
                InputData[WriteBank][Channel] <= Samples[Channel];
        end
        if (ReturnFire)
            OutputData[ReturnBank][ReturnChannel] <= ReturnData;
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [42:0] UnusedRaw;
    /* verilator lint_on UNUSEDSIGNAL */
    FirPool UPool (
        .Clk                (Clk),
        .ResetN             (ResetN),
        .Run                (PoolRun),
        .ChannelSegments    (Masks),
        .SValid             (PoolSValid),
        .SReady             (PoolSReady),
        .SChannel           (IssueChannel),
        .SBank              (IssueBank),
        .SampleData         (InputData[IssueBank][IssueChannel]),
        .MValid             (PoolMValid),
        .MReady             (1'b1),
        .MChannel           (ReturnChannel),
        .MBank              (ReturnBank),
        .MData              (ReturnData),
        .MRaw               (UnusedRaw),
        .MSaturated         (ReturnSaturated),
        .CoeffValid         (CoeffValid && ConfigAllowed && !ChannelValid && !StateClearValid),
        .CoeffReady         (PoolCoeffReady),
        .CoeffChannel       (CoeffChannel),
        .CoeffSegment       (CoeffSegment),
        .CoeffIndex         (CoeffIndex),
        .CoeffData          (CoeffData),
        .StateClearValid    (PoolClearValid),
        .StateClearReady    (PoolClearReady),
        .StateClearChannel  (PoolClearChannel),
        .ClearStatus        (ClearStatus),
        .ConfiguredChannels (PoolConfigured),
        .ConfigError        (PoolError),
        .Busy               (PoolBusy)
    );
endmodule

`default_nettype wire
