`timescale 1ns/1ps
`default_nettype none

module TbBusMonitor;
    logic        ACLK = 1'b0;
    logic        ARESETn = 1'b0;
    logic        AwValid = 1'b0, AwReady = 1'b0;
    logic [31:0] AwAddr = 32'd0;
    logic [2:0]  AwSize = 3'd0;
    logic [7:0]  AwLen = 8'd0;
    logic        WValid = 1'b0, WReady = 1'b0, WLast = 1'b0;
    logic [31:0] WDataLocal = 32'd0;
    logic        BValid = 1'b0, BReady = 1'b0;
    logic [1:0]  BResp = 2'd0;
    logic        RValid = 1'b0, RReady = 1'b0;
    logic [1:0]  RResp = 2'd0;
    logic [31:0] DebugMailbox;
    logic        DebugBusError;

    CpuMonitor Dut (.*);
    always #5 ACLK = ~ACLK;

    task automatic Step;
        @(negedge ACLK);
    endtask

    initial begin
        repeat (2) Step();
        if (DebugMailbox !== 0 || DebugBusError !== 0)
            $fatal(1, "monitor reset outputs are not zero");
        ARESETn = 1'b1;

        // AXI address and data are intentionally accepted on separate edges.
        AwValid = 1'b1; AwReady = 1'b1;
        AwAddr = 32'h2000_3ff0; AwSize = 3'd2; AwLen = 8'd0;
        Step();
        AwValid = 1'b0;
        WValid = 1'b1; WReady = 1'b1; WLast = 1'b1;
        WDataLocal = 32'h534d_4f4b;
        Step();
        WValid = 1'b0;
        BValid = 1'b1; BReady = 1'b1;
        Step();
        if (DebugMailbox !== 32'h534d_4f4b || DebugBusError)
            $fatal(1, "successful split AW/W/B did not update mailbox");

        // Wrong address is not a mailbox update even with an OKAY response.
        BValid = 1'b0;
        AwValid = 1'b1; AwAddr = 32'h2000_ffe0;
        WValid = 1'b1; WDataLocal = 32'h1234_5678;
        Step();
        AwValid = 1'b0; WValid = 1'b0; BValid = 1'b1;
        Step();
        if (DebugMailbox !== 32'h534d_4f4b)
            $fatal(1, "unmatched write altered mailbox");

        // B error is sticky and suppresses a matching mailbox write.
        BValid = 1'b0;
        AwValid = 1'b1; AwAddr = 32'h2000_3ff0;
        WValid = 1'b1; WDataLocal = 32'hdead_beef;
        Step();
        AwValid = 1'b0; WValid = 1'b0;
        BValid = 1'b1; BResp = 2'b10;
        Step();
        if (!DebugBusError || DebugMailbox !== 32'h534d_4f4b)
            $fatal(1, "write error was not sticky or corrupted mailbox");

        // R error is observed only on a completed response handshake.
        ARESETn = 1'b0;
        #1;
        if (DebugMailbox !== 0 || DebugBusError !== 0)
            $fatal(1, "asynchronous reset failed");
        BValid = 1'b0; BResp = 0;
        RValid = 1'b1; RReady = 1'b0; RResp = 2'b10;
        ARESETn = 1'b1;
        Step();
        if (DebugBusError)
            $fatal(1, "R error set without handshake");
        RReady = 1'b1;
        Step();
        if (!DebugBusError)
            $fatal(1, "R error handshake was not recorded");

        $display("PASS: cpu_bus_monitor split AW/W, mailbox, sticky errors, reset");
        $finish;
    end
endmodule

`default_nettype wire
