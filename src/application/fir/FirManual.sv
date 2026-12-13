`default_nettype none

// Static, hand-selected composition of 10+10+20+40+2 taps. There is no task
// scheduler. EnableSegments is an elaboration parameter, not a runtime CSR.
// All active units accept the same sample event. Each unit forwards delayed
// raw samples to the next, while filtered partial sums join in parallel.
module FirManual #(
    parameter logic [4:0] EnableSegments = 5'b11111
) (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           Run,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic signed [15:0]             SampleData,
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [15:0]             MData,
    output logic signed [42:0]             MRaw,
    output logic                           MSaturated,
    input  logic                           CoeffValid,
    output logic                           CoeffReady,
    input  logic        [2:0]              CoeffSegment,
    input  logic        [5:0]              CoeffIndex,
    input  logic signed [15:0]             CoeffData,
    input  logic                           StateClearValid,
    output logic                           StateClearReady,
    input  logic                           ClearStatus,
    output logic                           Configured,
    output logic                           ConfigError,
    output logic                           Busy
);
    logic               [4:0]  InputReady, OutputValid, CoeffReadyUnit;
    logic               [4:0]  ClearReadyUnit, ConfiguredUnit, ErrorUnit, BusyUnit;
    logic signed        [15:0] RawData [0:5];
    logic signed        [39:0] Partial [0:4];
    logic                      AllValid, AllReady, SampleFire;
    logic                      SumReady, SumValid, SumBusy;
    logic signed        [42:0] SumData;
    logic                      QuantizeReady;
    logic                      SegmentSelected;
    logic                      InvalidConfig;
    logic                      CoeffIssue;
    logic                      ClearIssue;

    assign RawData[0]    = SampleData;
    assign AllReady      = &(InputReady | ~EnableSegments);
    assign AllValid      = &(OutputValid | ~EnableSegments);
    assign Configured    = &(ConfiguredUnit | ~EnableSegments);
    assign ConfigError   = InvalidConfig || (|(ErrorUnit & EnableSegments));
    assign Busy          = (|(BusyUnit & EnableSegments)) || SumBusy || MValid;
    assign SReady        = Run && Configured && AllReady;
    assign SampleFire    = SValid && SReady;
    assign ClearIssue    = StateClearValid && StateClearReady;
    assign StateClearReady = !Run && !Busy && (&(ClearReadyUnit | ~EnableSegments));
    assign SegmentSelected = (CoeffSegment < 3'd5) && EnableSegments[CoeffSegment];
    assign CoeffReady    = !Run && !Busy && !StateClearValid &&
                          (!SegmentSelected || CoeffReadyUnit[CoeffSegment]);
    assign CoeffIssue    = CoeffValid && CoeffReady && SegmentSelected;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN)
            InvalidConfig <= 1'b0;
        else begin
            if (ClearStatus)
                InvalidConfig <= 1'b0;
            if (CoeffValid && CoeffReady && !SegmentSelected)
                InvalidConfig <= 1'b1;
        end
    end

    generate
        for (genvar Segment = 0; Segment < 5; Segment++) begin : GSegment
            localparam int unsigned Taps = Segment < 2 ? 10 :
                                           Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
            if (EnableSegments[Segment]) begin : GActive
                FirUnit #(.TapCount(Taps)) UUnit (
                    .Clk             (Clk),
                    .ResetN          (ResetN),
                    .Run             (Run),
                    .SValid          (SampleFire),
                    .SReady          (InputReady[Segment]),
                    .SampleData      (RawData[Segment]),
                    .MValid          (OutputValid[Segment]),
                    .MReady          (SumReady && AllValid),
                    .MData           (Partial[Segment]),
                    .DelayData       (RawData[Segment+1]),
                    .CoeffValid      (CoeffIssue && CoeffSegment == 3'(Segment)),
                    .CoeffReady      (CoeffReadyUnit[Segment]),
                    .CoeffIndex      (CoeffIndex),
                    .CoeffData       (CoeffData),
                    .StateClearValid (ClearIssue),
                    .StateClearReady (ClearReadyUnit[Segment]),
                    .ClearStatus     (ClearStatus),
                    .Configured      (ConfiguredUnit[Segment]),
                    .ConfigError     (ErrorUnit[Segment]),
                    .Busy            (BusyUnit[Segment])
                );
            end else begin : GBypass
                assign RawData[Segment+1] = RawData[Segment];
                assign Partial[Segment] = 40'sd0;
                assign InputReady[Segment] = 1'b1;
                assign OutputValid[Segment] = 1'b0;
                assign CoeffReadyUnit[Segment] = 1'b0;
                assign ClearReadyUnit[Segment] = 1'b1;
                assign ConfiguredUnit[Segment] = 1'b0;
                assign ErrorUnit[Segment] = 1'b0;
                assign BusyUnit[Segment] = 1'b0;
            end
        end
    endgenerate

    FirSum USum (
        .Clk         (Clk),
        .ResetN      (ResetN),
        .SValid      (AllValid),
        .SReady      (SumReady),
        .PartialData (Partial),
        .MValid      (SumValid),
        .MReady      (QuantizeReady),
        .MData       (SumData),
        .Busy        (SumBusy)
    );
    FirQuantize UOutput (
        .Clk        (Clk),
        .ResetN     (ResetN),
        .SValid     (SumValid),
        .SReady     (QuantizeReady),
        .RawData    (SumData),
        .MValid     (MValid),
        .MReady     (MReady),
        .MData      (MData),
        .MRaw       (MRaw),
        .MSaturated (MSaturated)
    );

    // The final raw-delay output is useful only when adding another segment.
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed         [15:0] UnusedTail = RawData[5];
    /* verilator lint_on UNUSEDSIGNAL */
    initial begin
        if (EnableSegments == 0)
            $error("FirManual requires at least one active segment");
    end
endmodule

`default_nettype wire
