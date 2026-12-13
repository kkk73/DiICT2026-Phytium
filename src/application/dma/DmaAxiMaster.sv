`default_nettype none

// One-outstanding AXI controller for memory copies. Read and write directions
// remain independent; responses are drained completely before reuse.
module DmaAxiMaster (
    input  logic                 Clk,
    input  logic                 ResetN,
    input  logic                 StopNew,
    output logic                 Idle,

    input  logic                 RdCmdValid,

    input  logic        [31:0]   RdCmdAddr,
    input  logic        [2:0]    RdCmdSize,
    input  logic        [7:0]    RdCmdLen,

    output logic                 RdBeatEvt,
    output logic        [3:0]    RdBeat,
    output logic                 RdDone,
    output logic                 RdError,

    input  logic                 WrCmdValid,

    input  logic        [31:0]   WrCmdAddr,
    input  logic        [2:0]    WrCmdSize,
    input  logic        [7:0]    WrCmdLen,
    input  logic                 WrDataValid,
    input  logic        [31:0]   WrDataLocal,

    output logic                 WrAwEvt,
    output logic                 WrBeatEvt,
    output logic        [4:0]    WrBeat,
    output logic                 WrDone,
    output logic                 WrError,

    output logic                 MAwValid,
    input  logic                 MAwReady,
    output logic        [31:0]   MAwAddr,
    output logic        [2:0]    MAwSize,
    output logic        [1:0]    MAwBurst,
    output logic        [7:0]    MAwLen,
    output logic                 MWValid,
    input  logic                 MWReady,
    output logic        [31:0]   MWData,
    output logic                 MWLast,
    input  logic                 MBValid,
    output logic                 MBReady,
    input  logic        [1:0]    MBResp,
    output logic                 MArValid,
    input  logic                 MArReady,
    output logic        [31:0]   MArAddr,
    output logic        [2:0]    MArSize,
    output logic        [1:0]    MArBurst,
    output logic        [7:0]    MArLen,
    input  logic                 MRValid,
    output logic                 MRReady,
    input  logic        [1:0]    MRResp,
    input  logic                 MRLast
);
    logic WrDataPhase, WrRespPhase;
    logic RdOffered, WrOffered;
    localparam logic [1:0] RespOkay = 2'b00;

    logic               RdActive;
    logic        [7:0]  RdCount, RdLen;
    logic               RdErrorSeen;
    logic               WrActive, WrWaitResp;
    logic        [7:0]  WrCount, WrLen;

    assign Idle = !RdActive && !WrActive && !RdOffered && !WrOffered;
    assign MArValid = !RdActive && RdCmdValid && (!StopNew || RdOffered);
    assign MArAddr = RdCmdAddr;
    assign MArSize = RdCmdSize;
    assign MArBurst = 2'b01;
    assign MArLen = RdCmdLen;
    assign MRReady = RdActive;
    assign RdBeat = RdCount[3:0];
    assign RdBeatEvt = RdActive && MRValid;
    assign RdDone = RdBeatEvt && MRLast;
    assign RdError = RdDone &&
        (RdErrorSeen || MRResp != RespOkay || (RdCount != RdLen));

    assign MAwValid = !WrActive && WrCmdValid && (!StopNew || WrOffered);
    assign MAwAddr = WrCmdAddr;
    assign MAwSize = WrCmdSize;
    assign MAwBurst = 2'b01;
    assign MAwLen = WrCmdLen;
    assign WrAwEvt = MAwValid && MAwReady;
    assign WrDataPhase = WrActive && !WrWaitResp;
    assign WrRespPhase = WrActive && WrWaitResp;
    assign MWValid = WrDataPhase && WrDataValid;
    assign MWData = WrDataLocal;
    assign MWLast = WrCount == WrLen;
    assign WrBeat = WrCount[4:0];
    assign WrBeatEvt = MWValid && MWReady;
    assign MBReady = WrRespPhase;
    assign WrDone = MBValid && MBReady;
    assign WrError = WrDone && MBResp != RespOkay;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            RdActive <= 1'b0;
            RdOffered <= 1'b0; WrOffered <= 1'b0;

            RdCount <= 0;
            RdLen <= 0;
            RdErrorSeen <= 1'b0;
            WrActive <= 1'b0;
            WrWaitResp <= 1'b0;

            WrCount <= 0;
            WrLen <= 0;
        end else begin
            // Once VALID has been offered, retain it through READY even if
            // the opposite direction reports an error meanwhile.
            RdOffered <= MArValid && !MArReady;
            WrOffered <= MAwValid && !MAwReady;
            if (MArValid && MArReady) begin
                RdActive <= 1'b1;

                RdCount <= 0;
                RdLen <= RdCmdLen;
                RdErrorSeen <= 1'b0;
            end else if (RdBeatEvt) begin
                if (MRResp != RespOkay || (MRLast != (RdCount == RdLen)))
                    RdErrorSeen <= 1'b1;
                if (MRLast) begin
                    RdActive <= 1'b0;
                end else if (RdCount != 8'hff) begin
                    // On a missing expected RLAST, continue accepting until
                    // the slave's real RLAST without allowing the count to wrap.
                    RdCount <= RdCount + 8'd1;
                end
            end

            if (MAwValid && MAwReady) begin
                WrActive <= 1'b1;
                WrWaitResp <= 1'b0;

                WrCount <= 0;
                WrLen <= WrCmdLen;
            end else if (WrBeatEvt) begin
                if (WrCount == WrLen)
                    WrWaitResp <= 1'b1;
                else
                    WrCount <= WrCount + 8'd1;
            end else if (WrDone) begin
                WrActive <= 1'b0;
                WrWaitResp <= 1'b0;
            end
        end
    end
endmodule

`default_nettype wire
