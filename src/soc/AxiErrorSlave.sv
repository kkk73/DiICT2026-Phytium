`default_nettype none

// Terminating AXI-subset slave for address windows which are mapped but not
// implemented.  It deliberately accepts a complete transaction and returns
// DECERR rather than stalling the crossbar forever.
//
// AW and W are independent channels.  WREADY is held low until AW has been
// captured, matching the project bus rule; the master may therefore present W
// before AW without losing a beat.  A malformed WLAST terminates the write at
// the first unambiguous boundary (early WLAST or the advertised beat count),
// and the response remains DECERR as required for this slave.
module AxiErrorSlave (
    input logic         ACLK,
    input logic         ARESETn,

    input logic         SAwValid,
    output logic        SAwReady,
    input logic  [31:0] SAwAddr,
    input logic  [2:0]  SAwSize,
    input logic  [1:0]  SAwBurst,
    input logic  [7:0]  SAwLen,

    input logic         SWValid,
    output logic        SWReady,
    input logic  [31:0] SWData,
    input logic         SWLast,

    output logic        SBValid,
    input logic         SBReady,
    output logic [1:0]  SBResp,

    input logic         SArValid,
    output logic        SArReady,
    input logic  [31:0] SArAddr,
    input logic  [2:0]  SArSize,
    input logic  [1:0]  SArBurst,
    input logic  [7:0]  SArLen,

    output logic        SRValid,
    input logic         SRReady,
    output logic [31:0] SRData,
    output logic [1:0]  SRResp,
    output logic        SRLast
);

    localparam logic [1:0] RespDecerr = 2'b11;

    logic               WrActiveQ;
    logic               WrBValidQ;
    logic        [7:0]  WrLenQ;
    logic        [8:0]  WrCountQ;

    logic               RdActiveQ;
    logic        [7:0]  RdLenQ;
    logic        [8:0]  RdCountQ;

    // There is one independent read and write context.  A response is held
    // until its READY handshake, so all response payload remains stable under
    // arbitrary master backpressure.
    always_comb begin
        SAwReady = !WrActiveQ && !WrBValidQ;
        SWReady  = WrActiveQ && !WrBValidQ;
        SBValid  = WrBValidQ;
        SBResp   = RespDecerr;

        SArReady = !RdActiveQ;
        SRValid  = RdActiveQ;
        SRData   = 32'd0;
        SRResp   = RespDecerr;
        SRLast   = (RdCountQ == {1'b0, RdLenQ});
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            WrActiveQ   <= 1'b0;
            WrBValidQ   <= 1'b0;
            WrLenQ      <= 8'd0;
            WrCountQ    <= 9'd0;
            RdActiveQ   <= 1'b0;
            RdLenQ      <= 8'd0;
            RdCountQ    <= 9'd0;
        end else begin
            // Capture AW independently of W.  The length is retained for the
            // complete write, including a 256-beat burst (AWLEN == 8'hff).
            if (SAwValid && SAwReady) begin
                WrActiveQ    <= 1'b1;
                WrBValidQ    <= 1'b0;
                WrLenQ       <= SAwLen;
                WrCountQ     <= 9'd0;
            end

            if (SWValid && SWReady) begin
                // End on an early WLAST or at the advertised final beat.  If
                // WLAST is absent on the final beat, accepting that beat lets
                // the slave recover without waiting forever for an invalid
                // extra beat.
                if (SWLast || (WrCountQ == {1'b0, WrLenQ})) begin
                    WrActiveQ <= 1'b0;
                    WrBValidQ <= 1'b1;
                end else begin
                    WrCountQ <= WrCountQ + 9'd1;
                end
            end

            if (WrBValidQ && SBReady)
                WrBValidQ <= 1'b0;

            // Read response generation is intentionally one beat at a time.
            // rd_count_q only advances on RVALID/RREADY, which makes RDATA,
            // RRESP and RLAST stable for the entire backpressure interval.
            if (SArValid && SArReady) begin
                RdActiveQ <= 1'b1;
                RdLenQ    <= SArLen;
                RdCountQ  <= 9'd0;
            end else if (RdActiveQ && SRValid && SRReady) begin
                if (RdCountQ == {1'b0, RdLenQ}) begin
                    RdActiveQ <= 1'b0;
                end else begin
                    RdCountQ <= RdCountQ + 9'd1;
                end
            end
        end
    end

    // These inputs are intentionally unused by an error target.  They remain
    // in the frozen slave interface so the module can be connected directly
    // to any crossbar slot without adapters.
    /* verilator lint_off UNUSEDSIGNAL */
    logic               UnusedInputs;
    always_comb begin
        UnusedInputs = ^{SAwAddr, SAwSize, SAwBurst, SWData,
                          SArAddr, SArSize, SArBurst};
    end
    /* verilator lint_on UNUSEDSIGNAL */

endmodule

`default_nettype wire
