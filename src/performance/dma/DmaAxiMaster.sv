`default_nettype none

// Shared one-outstanding AXI read/write controller for the two banked DMA
// datapaths. Read and write directions are independent, so an R beat and a W
// beat may still complete in the same cycle. The command owner is captured on
// the address handshake and remains stable until the real response completes.
module DmaAxiMaster #(
    parameter int DataBits = 32
) (
    input logic         Clk,
    input logic         ResetN,

    input logic         RdCmdValid,
    output logic        RdCmdReady,
    input logic         RdCmdOwner,
    input logic  [31:0] RdCmdAddr,
    input logic  [2:0]  RdCmdSize,
    input logic  [7:0]  RdCmdLen,
    output logic        RdOwner,
    output logic        RdPhase,
    output logic        RdSeen,
    output logic        RdBeatEvt,
    output logic [4:0]  RdBeat,
    output logic        RdDone,
    output logic        RdError,

    input logic         WrCmdValid,
    output logic        WrCmdReady,
    input logic         WrCmdOwner,
    input logic  [31:0] WrCmdAddr,
    input logic  [2:0]  WrCmdSize,
    input logic  [7:0]  WrCmdLen,
    input logic         WrDataValid,
    input logic  [DataBits-1:0] WrDataLocal,
    output logic        WrOwner,
    output logic        WrDataPhase,
    output logic        WrRespPhase,
    output logic        WrAwEvt,
    output logic        WrBeatEvt,
    output logic [4:0]  WrBeat,
    output logic        WrDone,
    output logic        WrError,

    output logic        MAwValid,
    input logic         MAwReady,
    output logic [31:0] MAwAddr,
    output logic [2:0]  MAwSize,
    output logic [1:0]  MAwBurst,
    output logic [7:0]  MAwLen,
    output logic        MWValid,
    input logic         MWReady,
    output logic [DataBits-1:0] MWData,
    output logic        MWLast,
    input logic         MBValid,
    output logic        MBReady,
    input logic  [1:0]  MBResp,
    output logic        MArValid,
    input logic         MArReady,
    output logic [31:0] MArAddr,
    output logic [2:0]  MArSize,
    output logic [1:0]  MArBurst,
    output logic [7:0]  MArLen,
    input logic         MRValid,
    output logic        MRReady,
    input logic  [1:0]  MRResp,
    input logic         MRLast
);
    localparam logic [1:0] RespOkay = 2'b00;

    logic               RdActive;
    logic        [7:0]  RdCount, RdLen;
    logic               RdErrorSeen;
    logic               WrActive, WrWaitResp;
    logic        [7:0]  WrCount, WrLen;

    assign RdCmdReady = !RdActive && MArReady;
    assign MArValid = !RdActive && RdCmdValid;
    assign MArAddr = RdCmdAddr;
    assign MArSize = RdCmdSize;
    assign MArBurst = 2'b01;
    assign MArLen = RdCmdLen;
    assign MRReady = RdActive;
    assign RdPhase = RdActive;
    assign RdSeen = RdCount != 0;
    assign RdBeat = RdCount[4:0];
    assign RdBeatEvt = RdActive && MRValid;
    assign RdDone = RdBeatEvt && MRLast;
    assign RdError = RdDone &&
        (RdErrorSeen || MRResp != RespOkay || (RdCount != RdLen));

    assign WrCmdReady = !WrActive && MAwReady;
    assign MAwValid = !WrActive && WrCmdValid;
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
            RdOwner <= 1'b0;
            RdCount <= 0;
            RdLen <= 0;
            RdErrorSeen <= 1'b0;
            WrActive <= 1'b0;
            WrWaitResp <= 1'b0;
            WrOwner <= 1'b0;
            WrCount <= 0;
            WrLen <= 0;
        end else begin
            if (MArValid && MArReady) begin
                RdActive <= 1'b1;
                RdOwner <= RdCmdOwner;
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
                WrOwner <= WrCmdOwner;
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
