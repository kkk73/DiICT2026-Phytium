/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

module TbCpuBandwidth #(
    parameter bit SplitClock = 1'b1,
    parameter int WideDataBits = 128,
    parameter int DataClockHz = 112500000,
    parameter string DmaImage = "workspace/performance/firmware/firmware-bandwidth.hex"
);
    logic          ACLK = 1'b0, ARESETn = 1'b0;
    logic          UartTxPin;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError;
    logic          MemoryAwValid, MemoryAwReady; logic [31:0] MemoryAwAddr; logic [2:0] MemoryAwSize; logic [1:0] MemoryAwBurst; logic [7:0] MemoryAwLen;
    logic          MemoryWValid, MemoryWReady; logic [31:0] MemoryWData; logic MemoryWLast; logic MemoryBValid, MemoryBReady; logic [1:0] MemoryBResp;
    logic          MemoryArValid, MemoryArReady; logic [31:0] MemoryArAddr; logic [2:0] MemoryArSize; logic [1:0] MemoryArBurst; logic [7:0] MemoryArLen;
    logic          MemoryRValid, MemoryRReady; logic [31:0] MemoryRData; logic [1:0] MemoryRResp; logic MemoryRLast;
    localparam logic [31:0] DmaPass = 32'h42414e50;
    localparam logic [31:0] DmaFail = 32'h42414e46;

    logic DataClock = 1'b0;
    always #(500000000.0/DataClockHz) DataClock = ~DataClock;
    always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
    wire PeripheralClock = SplitClock ? DataClock : ACLK;

    WideTypes::RequestT WideRequest, StorageRequest;
    WideTypes::ResponseT WideResponse, StorageResponse;
    AxiTypes::RequestT NarrowRequest;
    AxiTypes::ResponseT NarrowResponse;
    CpuSystem #(.SplitClock(SplitClock), .ProgramHex(DmaImage), .MemoryEnable(1'b1), .WideDataBits(WideDataBits)) Dut (
        .WideRequest(WideRequest), .WideResponse(WideResponse),
        .DataClk(PeripheralClock), .DataResetN(ARESETn),
        .ACLK(ACLK), .ARESETn(ARESETn),
        .CpuResetN(1'b1), .UartRxPin(1'b1),
        .DebugMailbox(MailboxValue),
        .DebugLockup(Lockup), .DebugBusError(BusError), .UartTxPin(UartTxPin), .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady), .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize), .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen), .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady), .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast), .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp), .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady), .MemoryArAddr(MemoryArAddr), .MemoryArSize(MemoryArSize), .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen), .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady), .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast)
    );
    assign NarrowRequest.AwValid=MemoryAwValid;
    assign NarrowRequest.AwAddr=MemoryAwAddr;
    assign NarrowRequest.AwSize=MemoryAwSize;
    assign NarrowRequest.AwBurst=MemoryAwBurst;
    assign NarrowRequest.AwLen=MemoryAwLen;
    assign NarrowRequest.WValid=MemoryWValid;
    assign NarrowRequest.WData=MemoryWData;
    assign NarrowRequest.WLast=MemoryWLast;
    assign NarrowRequest.BReady=MemoryBReady;
    assign NarrowRequest.ArValid=MemoryArValid;
    assign NarrowRequest.ArAddr=MemoryArAddr;
    assign NarrowRequest.ArSize=MemoryArSize;
    assign NarrowRequest.ArBurst=MemoryArBurst;
    assign NarrowRequest.ArLen=MemoryArLen;
    assign NarrowRequest.RReady=MemoryRReady;
    assign MemoryAwReady=NarrowResponse.AwReady;
    assign MemoryWReady=NarrowResponse.WReady;
    assign MemoryBValid=NarrowResponse.BValid;
    assign MemoryBResp=NarrowResponse.BResp;
    assign MemoryArReady=NarrowResponse.ArReady;
    assign MemoryRValid=NarrowResponse.RValid;
    assign MemoryRData=NarrowResponse.RData;
    assign MemoryRResp=NarrowResponse.RResp;
    assign MemoryRLast=NarrowResponse.RLast;
    WideMemoryBus #(.DataBits(WideDataBits)) UBus (
        .Clk(PeripheralClock), .ResetN(ARESETn), .NarrowRequest(NarrowRequest), .NarrowResponse(NarrowResponse),
        .WideRequest(WideRequest), .WideResponse(WideResponse),
        .MemoryRequest(StorageRequest), .MemoryResponse(StorageResponse)
    );
    WideDataMemory #(.DataBits(WideDataBits), .MemBytes(16384)) UMemory (
        .Clk(PeripheralClock), .ResetN(ARESETn), .Request(StorageRequest), .Response(StorageResponse)
    );
    logic [31:0] Info [0:27];
    logic [27:0] InfoSeen=0;
    logic [31:0] CpuWriteAddr=0;
    integer DataTicks=0, First=0, Window=0, ReadBeats=0, WriteBeats=0;
    logic Started=0;
    always @(posedge ACLK) if (ARESETn) begin
        if (Dut.AwValid && Dut.AwReady) CpuWriteAddr=Dut.AwAddr;
        if (Dut.WValid && Dut.WReady && CpuWriteAddr>=32'h20003000 && CpuWriteAddr<32'h20003070) begin
            Info[(CpuWriteAddr-32'h20003000)>>2]=Dut.WDataLocal;
            InfoSeen[(CpuWriteAddr-32'h20003000)>>2]=1;
        end
    end
    always @(posedge PeripheralClock) if (ARESETn) begin
        DataTicks++;
        if (!Started && WideRequest.ArValid && WideResponse.ArReady) begin Started=1; First=DataTicks; end
        if (WideResponse.RValid && WideRequest.RReady) ReadBeats++;
        if (WideRequest.WValid && WideResponse.WReady) WriteBeats++;
        if (WideResponse.BValid && WideRequest.BReady && WriteBeats==4096/(WideDataBits/8))
            Window=DataTicks-First+1;
    end


    integer        Cycles;
    initial begin
        bit            Passed;
        Passed = 1'b0;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK); ARESETn = 1'b1;
        for (Cycles = 0; Cycles < 800000; Cycles = Cycles + 1) begin
            @(posedge ACLK);
            if (MailboxValue === DmaPass) begin
                assert (&InfoSeen) else $fatal(1,"C firmware statistics incomplete");
                assert (Info[0]==WideDataBits && Info[1]==4096 && Info[23]==4096);
                assert (Info[5]==4096/(WideDataBits/8) && Info[8]==4096/(WideDataBits/8));
                assert (Info[24]==ReadBeats && Info[25]==WriteBeats && Info[27]==72000000);
                assert (ReadBeats==4096/(WideDataBits/8) && WriteBeats==ReadBeats && Window>0);
                assert (Info[16]==0 && Info[18]==0) else $fatal(1,"C observed DMA R backpressure or W source gap");
                $display("PERF_CPU_WIDE bits=%0d bytes=4096 cycles=%0d read_beats=%0d write_beats=%0d hw_cycles=%0d cpu_cycles=%0d data_hz=%0d",WideDataBits,Window,ReadBeats,WriteBeats,Info[2],Info[26],DataClockHz);
                $display("PASS Cortex-M0 C wide copy and complete readback bits=%0d",WideDataBits);
                Passed = 1'b1;
                break;
            end
            if (MailboxValue === DmaFail)
                $fatal(1, "Cortex-M0 DMA firmware reported failure at cycle %0d", Cycles);
            if (Lockup)
                $fatal(1, "Cortex-M0 LOCKUP during DMA smoke");
            if (BusError)
                $fatal(1, "Cortex-M0 bus error during DMA smoke");
        end
        if (!Passed)
            $fatal(1, "Cortex-M0 DMA smoke timeout mailbox=0x%08x", MailboxValue);
        $finish;
    end
endmodule

`default_nettype wire
