`timescale 1ns/1ps
`default_nettype none

module TbAhbAxi;
    localparam logic [1:0] Okay = 2'b00;
    localparam logic [1:0] Slverr = 2'b10;
    logic              Clk = 1'b0, ResetN = 1'b0;
    always #5 Clk = ~Clk;

    logic       [1:0]  Htrans; logic [2:0] Hsize; logic Hwrite;
    logic       [31:0] Haddr, Hwdata; logic Hready, Hresp; logic [31:0] Hrdata;
    logic              AwValid, AwReady; logic [2:0] AwSize; logic [1:0] AwBurst;
    logic       [7:0]  AwLen; logic [31:0] AwAddr;
    logic              WValid, WReady, WLast; logic [31:0] WDataLocal;
    logic              BValid, BReady; logic [1:0] BResp;
    logic              ArValid, ArReady; logic [2:0] ArSize; logic [1:0] ArBurst;
    logic       [7:0]  ArLen; logic [31:0] ArAddr;
    logic              RValid, RReady, RLast; logic [31:0] RDataLocal; logic [1:0] RResp;

    AhbAxiBridge Dut (
        .ACLK(Clk), .ARESETn(ResetN), .HtransI(Htrans), .HsizeI(Hsize),
        .HwriteI(Hwrite), .HaddrI(Haddr), .HwdataI(Hwdata),
        .HreadyO(Hready), .HrdataO(Hrdata), .HrespO(Hresp),
        .AwValid, .AwReady, .AwSize, .AwBurst, .AwLen, .AwAddr,
        .WValid, .WReady, .WLast, .WDataLocal, .BValid, .BReady, .BResp,
        .ArValid, .ArReady, .ArSize, .ArBurst, .ArLen, .ArAddr,
        .RValid, .RReady, .RLast, .RDataLocal, .RResp
    );

    integer            Errors = 0, Cycles = 0;
    logic              AwHold, WHold, ArHold;
    logic       [31:0] AwAddrQ, WDataQ, ArAddrQ;
    logic       [2:0]  AwSizeQ, ArSizeQ;

    task automatic Fail(input string Msg);
        begin Errors = Errors + 1; $display("[FAIL] %s", Msg); end
    endtask
    task automatic Check(input logic Cond, input string Msg);
        if (!Cond) Fail(Msg);
    endtask

    // Ready/valid payload stability checks for all three request channels.
    always @(posedge Clk) begin
        Cycles = Cycles + 1;
        if (AwHold && (!AwValid || AwAddr !== AwAddrQ || AwSize !== AwSizeQ))
            Fail("AW payload changed while stalled");
        if (WHold && (!WValid || WDataLocal !== WDataQ || !WLast))
            Fail("W payload changed while stalled");
        if (ArHold && (!ArValid || ArAddr !== ArAddrQ || ArSize !== ArSizeQ))
            Fail("AR payload changed while stalled");
        AwHold <= AwValid && !AwReady; AwAddrQ <= AwAddr; AwSizeQ <= AwSize;
        WHold <= WValid && !WReady; WDataQ <= WDataLocal;
        ArHold <= ArValid && !ArReady; ArAddrQ <= ArAddr; ArSizeQ <= ArSize;
    end

    task automatic InitAhb;
        begin
            Htrans = 2'b00; Hsize = 3'd2; Hwrite = 1'b0;
            Haddr = 32'd0; Hwdata = 32'd0;
            AwReady = 1'b0; WReady = 1'b0; BValid = 1'b0; BResp = Okay;
            ArReady = 1'b0; RValid = 1'b0; RLast = 1'b1; RDataLocal = 32'd0; RResp = Okay;
        end
    endtask

    task automatic StartAhb(input logic Wr, input logic [31:0] Addr,
                             input logic [31:0] Data, input logic [2:0] Size);
        begin
            @(negedge Clk); Htrans = 2'b10; Hwrite = Wr; Haddr = Addr;
            Hwdata = Data; Hsize = Size;
            while (!(Hready && Htrans[1])) @(posedge Clk);
            @(negedge Clk); Htrans = 2'b00;
        end
    endtask

    task automatic DoWrite(input logic [31:0] Addr, input logic [31:0] Data,
                            input logic [1:0]  Resp, input int AwDelay,
                            input int          WDelay, input int BDelay);
        integer            N;
        begin
            StartAhb(1'b1, Addr, Data, 3'd2);
            for (N = 0; N < AwDelay; N = N + 1) @(posedge Clk);
            @(negedge Clk); AwReady = 1'b1;
            while (!(AwValid && AwReady)) @(posedge Clk);
            @(negedge Clk); AwReady = 1'b0;
            for (N = 0; N < WDelay; N = N + 1) @(posedge Clk);
            @(negedge Clk); WReady = 1'b1;
            while (!(WValid && WReady)) @(posedge Clk);
            @(negedge Clk); WReady = 1'b0;
            for (N = 0; N < BDelay; N = N + 1) @(posedge Clk);
            @(negedge Clk); BResp = Resp; BValid = 1'b1;
            while (!(BValid && BReady)) @(posedge Clk);
            @(negedge Clk); BValid = 1'b0;
            while (!Hready) @(posedge Clk);
            Check(Hresp === (Resp[1] == 1'b1), "AHB write HRESP mapping");
        end
    endtask

    task automatic DoRead(input logic [31:0] Addr,
                           input logic [31:0] AxiData,
                           input logic [31:0] AhbData,
                           input logic [2:0]  Size, input logic [1:0] Resp,
                           input int          ArDelay, input int RDelay);
        integer            N;
        begin
            StartAhb(1'b0, Addr, 32'd0, Size);
            for (N = 0; N < ArDelay; N = N + 1) @(posedge Clk);
            @(negedge Clk); ArReady = 1'b1;
            while (!(ArValid && ArReady)) @(posedge Clk);
            @(negedge Clk); ArReady = 1'b0;
            for (N = 0; N < RDelay; N = N + 1) @(posedge Clk);
            @(negedge Clk); RDataLocal = AxiData; RResp = Resp; RLast = 1'b1; RValid = 1'b1;
            while (!(RValid && RReady)) @(posedge Clk);
            @(negedge Clk); RValid = 1'b0;
            while (!Hready) @(posedge Clk);
            Check(Hrdata === AhbData, "AHB read data/lane mapping");
            Check(Hresp === (Resp[1] == 1'b1), "AHB read HRESP mapping");
        end
    endtask

    initial begin
        InitAhb(); AwHold = 0; WHold = 0; ArHold = 0;
        repeat (3) @(posedge Clk); ResetN = 1'b1;
        // Read: AR backpressure and delayed R response.
        DoRead(32'h0000_0100, 32'h1234_5678, 32'h1234_5678, 3'd2, Okay, 3, 3);
        // Project AXI right-aligns reads smaller than a word.  AHB presents
        // them in the byte lanes selected by HADDR.
        DoRead(32'h0000_0110, 32'h0000_00a0, 32'h0000_00a0, 3'd0, Okay, 0, 0);
        DoRead(32'h0000_0111, 32'h0000_00a1, 32'h0000_a100, 3'd0, Okay, 0, 0);
        DoRead(32'h0000_0112, 32'h0000_00a2, 32'h00a2_0000, 3'd0, Okay, 0, 0);
        DoRead(32'h0000_0113, 32'h0000_00a3, 32'ha300_0000, 3'd0, Okay, 0, 0);
        DoRead(32'h0000_0120, 32'h0000_b1b0, 32'h0000_b1b0, 3'd1, Okay, 0, 0);
        DoRead(32'h0000_0122, 32'h0000_b3b2, 32'hb3b2_0000, 3'd1, Okay, 0, 0);
        // Write: independent AW/W backpressure and delayed B response.
        DoWrite(32'h2000_0020, 32'hcafebabe, Okay, 3, 2, 3);
        // Error mappings in both directions.
        DoRead(32'h4000_0000, 32'hdead_beef, 32'hdead_beef, 3'd2, Slverr, 1, 2);
        DoWrite(32'h2000_0024, 32'hfeed_face, Slverr, 2, 2, 1);
        // AHB response cycle immediately followed by another transfer.
        DoRead(32'h0000_0130, 32'h0bad_f00d, 32'h0bad_f00d, 3'd2, Okay, 0, 0);
        DoWrite(32'h2000_0028, 32'h55aa_33cc, Okay, 0, 0, 0);
        if (Errors == 0)
            $display("[PASS] cm0_ahb_axi protocol regression cycles=%0d", Cycles);
        else
            $fatal(1, "cm0_ahb_axi regression failures=%0d", Errors);
        $finish;
    end
endmodule

`default_nettype wire
