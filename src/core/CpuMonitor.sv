`default_nettype none

// Passive observation of completed CPU AXI transactions. This leaf module
// does not drive or otherwise feed back into any AXI channel.
module CpuMonitor (
    input logic         ACLK,
    input logic         ARESETn,
    input logic         AwValid,
    input logic         AwReady,
    input logic  [31:0] AwAddr,
    input logic  [2:0]  AwSize,
    input logic  [7:0]  AwLen,
    input logic         WValid,
    input logic         WReady,
    input logic         WLast,
    input logic  [31:0] WDataLocal,
    input logic         BValid,
    input logic         BReady,
    input logic  [1:0]  BResp,
    input logic         RValid,
    input logic         RReady,
    input logic  [1:0]  RResp,
    output logic [31:0] DebugMailbox,
    output logic        DebugBusError
);
    logic               MailboxAwSeen;
    logic               MailboxAwMatch;
    logic               MailboxWSeen;
    logic        [31:0] MailboxWData;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            DebugMailbox <= 32'd0;
            DebugBusError <= 1'b0;
            MailboxAwSeen <= 1'b0;
            MailboxAwMatch <= 1'b0;
            MailboxWSeen <= 1'b0;
            MailboxWData <= 32'd0;
        end else begin
            if (AwValid && AwReady) begin
                MailboxAwSeen <= 1'b1;
                MailboxAwMatch <= (AwAddr == 32'h2000_3ff0) &&
                                    (AwSize == 3'd2) && (AwLen == 8'd0);
            end
            if (WValid && WReady && WLast) begin
                MailboxWSeen <= 1'b1;
                MailboxWData <= WDataLocal;
            end
            if (BValid && BReady) begin
                if (BResp != 2'b00)
                    DebugBusError <= 1'b1;
                if ((BResp == 2'b00) && MailboxAwSeen && MailboxAwMatch &&
                    MailboxWSeen)
                    DebugMailbox <= MailboxWData;
                MailboxAwSeen <= 1'b0;
                MailboxAwMatch <= 1'b0;
                MailboxWSeen <= 1'b0;
            end
            if (RValid && RReady && (RResp != 2'b00))
                DebugBusError <= 1'b1;
        end
    end
endmodule

`default_nettype wire
