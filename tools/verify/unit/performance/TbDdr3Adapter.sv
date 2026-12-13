`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PROCASSINIT */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off SYNCASYNCNET */

module TbDdr3Adapter #(parameter bit FastAddressCheck = 1'b0);
    logic              Clk=0, resetn=0, Calibrated=0;
    always #5 Clk = ~Clk;

    logic              AwValidLocal, AwReadyLocal; logic [31:0] AwAddrLocal; logic [2:0] AwSizeLocal; logic [1:0] AwBurstLocal; logic [7:0] AwLenLocal;
    logic              WValidLocal, WReadyLocal; logic [31:0] WDataLocal2; logic WLastLocal;
    logic              BValidLocal, BReadyLocal; logic [1:0] BRespLocal;
    logic              ArValidLocal, ArReadyLocal; logic [31:0] ArAddrLocal; logic [2:0] ArSizeLocal; logic [1:0] ArBurstLocal; logic [7:0] ArLenLocal;
    logic              RValidLocal, RReadyLocal; logic [31:0] RDataLocal2; logic [1:0] RRespLocal; logic RLastLocal;

    logic       [0:0]  MAwid, MArid, MBid, MRid; logic [28:0] MAwAddr, MArAddr;
    logic       [7:0]  MAwLen, MArLen; logic [2:0] MAwSize, MArSize; logic [1:0] MAwBurst, MArBurst;
    logic       [0:0]  MAwlock, MArlock; logic [3:0] MAwcache, MArcache, MAwqos, MArqos;
    logic       [2:0]  MAwprot, MArprot; logic MAwValid, MAwReady;
    logic       [31:0] MWData, MRData; logic [3:0] MWstrb; logic MWLast, MWValid, MWReady;
    logic       [1:0]  MBResp, MRResp; logic MBValid, MBReady;
    logic              MArValid, MArReady, MRValid, MRReady, MRLast;

    if (FastAddressCheck) begin : GAddressMath
        initial begin
            logic [31:0] Address;
            logic [63:0] ExpectedEnd;
            logic Expected;
            integer Cases;
            Cases = 0;
            for (int Offset = 0; Offset < 4096; Offset++) begin
                for (int Len = 0; Len < 256; Len++) begin
                    case (Len % 4)
                        0: Address = 32'h60000000;
                        1: Address = 32'h6ffff000;
                        2: Address = 32'h5ffff000;
                        3: Address = 32'h70000000;
                    endcase
                    Address = Address | 32'(Offset);
                    for (int Size = 0; Size < 3; Size++) begin
                        for (int Burst = 0; Burst < 2; Burst++) begin
                            ExpectedEnd = {32'd0, Address} +
                                ((Burst == 1 ? 64'(Len + 1) : 64'd1) << Size) - 64'd1;
                            Expected = Address >= 32'h60000000 && Address < 32'h70000000 &&
                                ExpectedEnd < 64'h70000000 &&
                                ((Address & ((32'd1 << Size)-1)) == 0) &&
                                ((Burst == 0) || ExpectedEnd[63:12] == {32'd0, Address[31:12]});
                            if (Dut.ValidShape(Address, 3'(Size), 2'(Burst), 8'(Len)) !== Expected)
                                $fatal(1, "DDR request shape mismatch addr=%h len=%0d size=%0d", Address, Len, Size);
                            Cases++;
                        end
                    end
                end
            end
            $display("DDR_ADDRESS_CHECK PASS cases=%0d", Cases);
        end
    end

    DdrAdapter #(.FastAddressCheck(FastAddressCheck)) Dut (
        .ACLK(Clk), .ARESETn(resetn), .Calibrated(Calibrated),
        .SAwValid(AwValidLocal), .SAwReady(AwReadyLocal), .SAwAddr(AwAddrLocal), .SAwSize(AwSizeLocal), .SAwBurst(AwBurstLocal), .SAwLen(AwLenLocal),
        .SWValid(WValidLocal), .SWReady(WReadyLocal), .SWData(WDataLocal2), .SWLast(WLastLocal), .SBValid(BValidLocal), .SBReady(BReadyLocal), .SBResp(BRespLocal),
        .SArValid(ArValidLocal), .SArReady(ArReadyLocal), .SArAddr(ArAddrLocal), .SArSize(ArSizeLocal), .SArBurst(ArBurstLocal), .SArLen(ArLenLocal),
        .SRValid(RValidLocal), .SRReady(RReadyLocal), .SRData(RDataLocal2), .SRResp(RRespLocal), .SRLast(RLastLocal),
        .MAwid(MAwid), .MAwAddr(MAwAddr), .MAwLen(MAwLen), .MAwSize(MAwSize), .MAwBurst(MAwBurst), .MAwlock(MAwlock), .MAwcache(MAwcache), .MAwprot(MAwprot), .MAwqos(MAwqos), .MAwValid(MAwValid), .MAwReady(MAwReady),
        .MWData(MWData), .MWstrb(MWstrb), .MWLast(MWLast), .MWValid(MWValid), .MWReady(MWReady), .MBid(MBid), .MBResp(MBResp), .MBValid(MBValid), .MBReady(MBReady),
        .MArid(MArid), .MArAddr(MArAddr), .MArLen(MArLen), .MArSize(MArSize), .MArBurst(MArBurst), .MArlock(MArlock), .MArcache(MArcache), .MArprot(MArprot), .MArqos(MArqos), .MArValid(MArValid), .MArReady(MArReady), .MRid(MRid), .MRData(MRData), .MRResp(MRResp), .MRLast(MRLast), .MRValid(MRValid), .MRReady(MRReady)
    );

    logic              AwGate=0, WGate=1, BPending=0, ArGate=1, ModelRValid=0;
    logic       [1:0]  ModelBResp=0, ModelRResp=0;
    logic       [31:0] ModelRAddr;
    logic       [2:0]  ModelRSize;
    logic       [1:0]  ModelRBurst;
    logic       [7:0]  ModelRLen, ModelRCount;
    integer            RdDelay=0;
    assign MAwReady = AwGate;
    assign MWReady = WGate;
    assign MBValid = BPending;
    assign MBResp = ModelBResp;
    assign MBid = 1'b0;
    assign MArReady = ArGate;
    assign MRValid = ModelRValid;
    assign MRResp = ModelRResp;
    assign MRid = 1'b0;
    assign MRLast = (ModelRCount == ModelRLen);
    logic       [3:0]  LastWstrb; logic [31:0] LastWData;
    logic       [3:0]  WstrbLog [0:15]; logic [31:0] WDataLog [0:15]; integer WbeatCount;
    assign MRData = 32'h44332211;

    always_ff @(posedge Clk) begin
        if (!resetn) begin
            BPending <= 0; ModelRValid <= 0; RdDelay <= 0; ModelRCount <= 0;
        end else begin
            if (MWValid && MWReady) begin
                LastWstrb <= MWstrb; LastWData <= MWData;
                if (WbeatCount < 16) begin
                    WstrbLog[WbeatCount] <= MWstrb;
                    WDataLog[WbeatCount] <= MWData;
                    WbeatCount <= WbeatCount + 1;
                end
                BPending <= 1'b1; ModelBResp <= 2'b00;
            end
            if (MBValid && MBReady) BPending <= 1'b0;
            if (MArValid && MArReady) begin
                ModelRAddr <= {3'd0,MArAddr}; ModelRSize <= MArSize; ModelRBurst <= MArBurst;
                ModelRLen <= MArLen; ModelRCount <= 0; RdDelay <= 2;
            end
            if (RdDelay != 0) begin
                RdDelay <= RdDelay - 1;
                if (RdDelay == 1) ModelRValid <= 1'b1;
            end
            if (MRValid && MRReady) begin
                if (MRLast) ModelRValid <= 1'b0;
                else begin
                    ModelRCount <= ModelRCount + 1'b1;
                    if (ModelRBurst == 2'b01) ModelRAddr <= ModelRAddr + (32'd1 << ModelRSize);
                end
            end
        end
    end

    task automatic Check(input logic Condition, input string Message);
        if (!Condition) $fatal(1, "FAIL: %s", Message);
    endtask

    task automatic WriteTx(input logic [31:0] Address, input logic [2:0] Size, input logic [1:0] Burst, input logic [7:0] Length, input logic [31:0] FirstData);
        integer            I;
        begin
            WbeatCount=0; AwAddrLocal=Address; AwSizeLocal=Size; AwBurstLocal=Burst; AwLenLocal=Length; AwValidLocal=1; 
            while (!AwReadyLocal) @(posedge Clk);
            @(posedge Clk); AwValidLocal=0;
            for (I=0; I<=Length; I=I+1) begin
                WDataLocal2=FirstData+I; WLastLocal=(I==Length); WValidLocal=1;
                while (!WReadyLocal) @(posedge Clk);
                @(posedge Clk); WValidLocal=0;
            end
            BReadyLocal=1; while (!BValidLocal) @(posedge Clk);
            Check(BRespLocal==2'b00, "write response"); @(posedge Clk); BReadyLocal=0;
        end
    endtask

    task automatic BadWrite(input logic [31:0] Address, input logic [2:0] Size,
                             input logic [1:0]  Burst, input logic [7:0] Length,
                             input logic [1:0]  ExpectedResp);
        begin
            AwAddrLocal=Address; AwSizeLocal=Size; AwBurstLocal=Burst; AwLenLocal=Length; AwValidLocal=1;
            while (!AwReadyLocal) @(posedge Clk); @(posedge Clk); AwValidLocal=0;
            WDataLocal2=32'hdead_beef; WLastLocal=1; WValidLocal=1;
            while (!WReadyLocal) @(posedge Clk); @(posedge Clk); WValidLocal=0;
            BReadyLocal=1; while (!BValidLocal) @(posedge Clk);
            Check(BRespLocal==ExpectedResp, "invalid write response"); @(posedge Clk); BReadyLocal=0;
        end
    endtask

    task automatic ReadTx(input logic [31:0] Address, input logic [2:0] Size, input logic [1:0] Burst, input logic [7:0] Length, input logic [31:0] ExpectedLocal);
        integer            I;
        begin
            ArAddrLocal=Address; ArSizeLocal=Size; ArBurstLocal=Burst; ArLenLocal=Length; ArValidLocal=1;
            while (!ArReadyLocal) @(posedge Clk);
            @(posedge Clk); ArValidLocal=0; RReadyLocal=1;
            for (I=0; I<=Length; I=I+1) begin
                while (!RValidLocal) @(posedge Clk);
                Check(RRespLocal==2'b00, "read response");
                if (I==0) Check(RDataLocal2==ExpectedLocal, "right-aligned read data");
                Check(RLastLocal == (I==Length), "read last"); @(posedge Clk);
            end
            RReadyLocal=0;
        end
    endtask

    initial begin
        AwValidLocal=0; WValidLocal=0; BReadyLocal=0; ArValidLocal=0; RReadyLocal=0;
        repeat (3) @(posedge Clk); resetn=1;
        @(posedge Clk); Check(!AwReadyLocal && !ArReadyLocal, "calibration gate"); Calibrated=1;
        // AW backpressure, then byte/half/word WSTRB and project WDATA lanes.
        AwGate=0; fork begin WriteTx(32'h6000_0001,3'd0,2'b00,0,32'h1122A3B4); end join_none
        repeat (3) @(posedge Clk); AwGate=1; #1;
        repeat (8) @(posedge Clk);
        Check(LastWstrb==4'b0010, "byte WSTRB");
        Check(LastWData==32'h1122A3B4, "byte WDATA lane preservation");
        WriteTx(32'h6000_0002,3'd1,2'b00,0,32'h5566AABB);
        Check(LastWstrb==4'b1100, "halfword WSTRB");
        Check(LastWData==32'h5566AABB, "halfword WDATA lane preservation");
        WriteTx(32'h6000_0001,3'd0,2'b01,2,32'h00001020);
        Check(WstrbLog[0]==4'b0010 && WstrbLog[1]==4'b0100 && WstrbLog[2]==4'b1000, "byte INCR WSTRB per beat");
        WriteTx(32'h6000_0000,3'd1,2'b01,1,32'h00002030);
        Check(WstrbLog[0]==4'b0011 && WstrbLog[1]==4'b1100, "halfword INCR WSTRB per beat");
        WriteTx(32'h6000_0001,3'd0,2'b00,2,32'h00003040);
        Check(WstrbLog[0]==4'b0010 && WstrbLog[1]==4'b0010 && WstrbLog[2]==4'b0010, "FIXED WSTRB per beat");
        WriteTx(32'h6000_0000,3'd2,2'b01,2,32'h01020304);
        Check(LastWstrb==4'b1111, "word WSTRB");
        BadWrite(32'h5000_0000,3'd2,2'b00,0,2'b11);
        BadWrite(32'h6000_0ffe,3'd1,2'b01,1,2'b10);
        WriteTx(32'h6000_0001,3'd0,2'b00,1,32'h00000080);
        ReadTx(32'h6000_0001,3'd0,2'b00,0,32'h00000022);
        ReadTx(32'h6000_0002,3'd1,2'b00,0,32'h00004433);
        ReadTx(32'h6000_0000,3'd2,2'b01,1,32'h44332211);
        $display("PASS: ddr3_axi_adapter protocol/lane test");
        $finish;
    end
endmodule

`default_nettype wire
/* verilator lint_on SYNCASYNCNET */
/* verilator lint_on WIDTHEXPAND */
/* verilator lint_on PROCASSINIT */
/* verilator lint_on UNUSEDSIGNAL */
