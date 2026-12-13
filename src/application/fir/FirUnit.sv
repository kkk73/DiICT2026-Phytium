`default_nettype none

// One independently configured FIR segment. History advances only on an
// accepted sample. DelayData forwards the unfiltered sample TapCount inputs
// earlier, so segments can be connected by hand without copying histories.
module FirUnit #(
    parameter int unsigned TapCount = 10
) (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           Run,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic signed [15:0]             SampleData,
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [39:0]             MData,
    output logic signed [15:0]             DelayData,
    input  logic                           CoeffValid,
    output logic                           CoeffReady,
    input  logic        [5:0]              CoeffIndex,
    input  logic signed [15:0]             CoeffData,
    input  logic                           StateClearValid,
    output logic                           StateClearReady,
    input  logic                           ClearStatus,
    output logic                           Configured,
    output logic                           ConfigError,
    output logic                           Busy
);

    logic signed        [15:0]         History [0:TapCount-1];
    logic signed        [15:0]         Coefficients [0:TapCount-1];
    logic               [TapCount-1:0] CoeffWritten;
    logic signed        [15:0]         Samples [0:TapCount-1];
    logic                              MathReady;
    logic                              SampleFire;
    logic                              CoeffFire;
    logic                              ClearFire;

    assign Configured      = &CoeffWritten;
    assign SReady          = Run && Configured && MathReady;
    assign SampleFire      = SValid && SReady;
    assign DelayData       = History[TapCount-1];
    assign StateClearReady = !Run && !Busy;
    assign CoeffReady      = !Run && !Busy && !StateClearValid;
    assign CoeffFire       = CoeffValid && CoeffReady;
    assign ClearFire       = StateClearValid && StateClearReady;

    // Clear takes priority over coefficient loading. Coefficients survive a
    // history clear, and history survives coefficient changes while stopped.
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            CoeffWritten <= '0;
            ConfigError <= 1'b0;
            for (int Tap = 0; Tap < TapCount; Tap++)
                History[Tap] <= 16'sd0;
        end else begin
            if (ClearStatus)
                ConfigError <= 1'b0;
            if (CoeffFire) begin
                if (CoeffIndex < 6'(TapCount)) begin
                    for (int Tap = 0; Tap < TapCount; Tap++)
                        if (CoeffIndex == 6'(Tap))
                            CoeffWritten[Tap] <= 1'b1;
                end else begin
                    ConfigError <= 1'b1;
                end
            end
            if (ClearFire) begin
                for (int Tap = 0; Tap < TapCount; Tap++)
                    History[Tap] <= 16'sd0;
            end else if (SampleFire) begin
                for (int Tap = TapCount-1; Tap > 0; Tap--)
                    History[Tap] <= History[Tap-1];
                History[0] <= SampleData;
            end
        end
    end

    // No reset is needed for coefficients: every tap must be written before
    // SReady can assert. One storage bank suffices because writes require a
    // stopped unit with its old results completely drained.
    always_ff @(posedge Clk) begin
        if (CoeffFire) begin
            for (int Tap = 0; Tap < TapCount; Tap++)
                if (CoeffIndex == 6'(Tap))
                    Coefficients[Tap] <= CoeffData;
        end
    end

    assign Samples[0] = SampleData;
    for (genvar Tap = 1; Tap < TapCount; Tap++) begin : GSamples
        assign Samples[Tap] = History[Tap-1];
    end
    FirMath #(.TapCount(TapCount)) UMath (
        .Clk          (Clk),
        .ResetN       (ResetN),
        .SValid       (SampleFire),
        .SReady       (MathReady),
        .SActive      (1'b1),
        .Samples      (Samples),
        .Coefficients (Coefficients),
        .MValid       (MValid),
        .MReady       (MReady),
        .MData        (MData),
        .Busy         (Busy)
    );

    initial begin
        if (!(TapCount == 1 || TapCount == 2 || TapCount == 10 || TapCount == 20 || TapCount == 40))
            $error("FirUnit TapCount must be 1, 2, 10, 20 or 40");
    end
endmodule

`default_nettype wire
