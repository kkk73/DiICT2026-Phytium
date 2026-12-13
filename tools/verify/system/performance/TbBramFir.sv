/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

// 实际 BRAM RTL + 真实 M0/C 程序；串口返回的数据与独立卷积模型比较。
module TbBramFir #(
    parameter string BoardImage = "workspace/performance/firmware/firmware-board-bram.hex",
    parameter int Samples = 64,
    parameter int AverageLength = 9,
    parameter int Repeats = 1,
    parameter bit CopyOnly = 1'b0,
    parameter int CopyBytes = 4096,
    parameter bit Quiet = 1'b0,
    parameter int DataBytes = 16384,
    parameter int WideDataBits = 128,
    parameter int DataClockHz = 105000000
);
    logic CpuClk = 0, DataClk = 0, ResetN = 0;
    logic UartRx = 1, UartTx, Lockup, BusError;
    logic [31:0] Mailbox;
    AxiTypes::RequestT MemoryRequest;
    AxiTypes::ResponseT MemoryResponse;
    localparam int BitCycles = 16 * ((DataClockHz + 8 * 115200) / (16 * 115200));
    localparam int Amplitude = 1200;
    localparam int HalfPeriod = 4;
    logic HelpReady = 0, SquareReady = 0, FilterReady = 0, Finished = 0;
    logic FirCountsGood = 0, DmaCountsGood = 0, SummaryGood = 0, InfoGood = 0;
    integer Rows = 0, Ticks = 0, FirstCycle = 0, WindowCycles = 0;
    integer ReadBeats = 0, WriteBeats = 0, OverlapCycles = 0;
    logic Measuring = 0, Measured = 0;
    logic [31:0] InputHash, OutputHash;
    string Line, Capture;
    always #6.944 CpuClk = ~CpuClk;
    always #(500000000.0 / DataClockHz) DataClk = ~DataClk;

    WideTypes::RequestT DmaWideRequest, StorageRequest;
    WideTypes::ResponseT DmaWideResponse, StorageResponse;
    CpuSystem #(.ProgramHex(BoardImage), .MemoryEnable(1'b1), .SplitClock(1'b1), .WideDataBits(WideDataBits), .DataBytes(DataBytes)) Dut (
        .WideRequest(DmaWideRequest), .WideResponse(DmaWideResponse),
        .ACLK(CpuClk), .ARESETn(ResetN), .DataClk(DataClk), .DataResetN(ResetN),
        .CpuResetN(1'b1), .UartRxPin(UartRx), .UartTxPin(UartTx),
        .DebugMailbox(Mailbox), .DebugLockup(Lockup), .DebugBusError(BusError),
        .MemoryAwValid(MemoryRequest.AwValid),
        .MemoryAwAddr(MemoryRequest.AwAddr),
        .MemoryAwSize(MemoryRequest.AwSize),
        .MemoryAwBurst(MemoryRequest.AwBurst),
        .MemoryAwLen(MemoryRequest.AwLen),
        .MemoryWValid(MemoryRequest.WValid),
        .MemoryWData(MemoryRequest.WData),
        .MemoryWLast(MemoryRequest.WLast),
        .MemoryBReady(MemoryRequest.BReady),
        .MemoryArValid(MemoryRequest.ArValid),
        .MemoryArAddr(MemoryRequest.ArAddr),
        .MemoryArSize(MemoryRequest.ArSize),
        .MemoryArBurst(MemoryRequest.ArBurst),
        .MemoryArLen(MemoryRequest.ArLen),
        .MemoryRReady(MemoryRequest.RReady),
        .MemoryAwReady(MemoryResponse.AwReady),
        .MemoryWReady(MemoryResponse.WReady),
        .MemoryBValid(MemoryResponse.BValid),
        .MemoryBResp(MemoryResponse.BResp),
        .MemoryArReady(MemoryResponse.ArReady),
        .MemoryRValid(MemoryResponse.RValid),
        .MemoryRData(MemoryResponse.RData),
        .MemoryRResp(MemoryResponse.RResp),
        .MemoryRLast(MemoryResponse.RLast)
    );
    WideMemoryBus #(.DataBits(WideDataBits)) UDataBus (
        .Clk(DataClk), .ResetN(ResetN), .NarrowRequest(MemoryRequest), .NarrowResponse(MemoryResponse),
        .WideRequest(DmaWideRequest), .WideResponse(DmaWideResponse),
        .MemoryRequest(StorageRequest), .MemoryResponse(StorageResponse)
    );
    WideDataMemory #(.MemBytes(DataBytes), .DataBits(WideDataBits)) UMemory (
        .Clk(DataClk), .ResetN(ResetN), .Request(StorageRequest), .Response(StorageResponse)
    );

    function automatic int InputSample(input int Index);
        InputSample = ((Index / HalfPeriod) % 2) == 0 ? Amplitude : -Amplitude;
    endfunction
    function automatic int ExpectedSample(input int Index);
        longint signed Sum, Rounded;
        begin
            Sum = 0;
            for (int Tap = 0; Tap < AverageLength; Tap++) begin
                int Coefficient;
                Coefficient = AverageLength == 1 ? 32767 : 32768/AverageLength;
                if (AverageLength == 9) Coefficient = Tap == 4 ? 3640 : 3641;
                else if (Tap == (AverageLength-1)/2 || Tap == AverageLength/2)
                    Coefficient += (AverageLength%2 != 0) ? 32768-Coefficient*AverageLength : (32768-Coefficient*AverageLength)/2;
                if (Index >= Tap) Sum += 64'(InputSample(Index-Tap))*64'(Coefficient);
            end
            Rounded = Sum >= 0 ? (Sum + 16384) >>> 15 : -((-Sum + 16384) >>> 15);
            if (Rounded > 32767) Rounded = 32767;
            if (Rounded < -32768) Rounded = -32768;
            ExpectedSample = 32'(Rounded);
        end
    endfunction
    function automatic logic [31:0] HashSample(input logic [31:0] Hash, input int Value);
        logic [31:0] Next;
        logic [15:0] Word;
        begin
            Word = 16'(Value);
            Next = (Hash ^ {24'd0, Word[7:0]}) * 32'd16777619;
            HashSample = (Next ^ {24'd0, Word[15:8]}) * 32'd16777619;
        end
    endfunction
    function automatic bit Contains(input string Text, input string Part);
        for (int Index = 0; Index + Part.len() <= Text.len(); Index++)
            if (Text.substr(Index, Index + Part.len() - 1) == Part) return 1;
        return 0;
    endfunction

    task automatic CheckLine(input string Text);
        integer Index, InputValue, OutputValue, Accepted, Produced, Bytes, Rbeats, Wbeats, Bits, Cycles, CpuCycles, Hertz;
        begin
            if (Contains(Text, "BOARD_BRAM firmware=")) begin
                InfoGood = Contains(Text, "fir_core_lanes=3 fir_core_latency=12 fir_stream_lanes=1") && Contains(Text, "cpu_mhz=72") && Contains(Text, "memory=BRAM") && Contains(Text, $sformatf("data_hz=%0d", DataClockHz)) &&
                           Contains(Text, $sformatf("data_bytes=%0d max_samples=%0d", DataBytes, DataBytes / 4));
            end
            if (Text == "Defaults: square 12000 8 64; filter avg9\r\n") HelpReady = 1;
            if (Text == "OK square\r\n") SquareReady = 1;
            if (Text == (AverageLength == 9 ? "OK filter avg9\r\n" : $sformatf("OK filter avg %0d\r\n",AverageLength))) FilterReady = 1;
            if ($sscanf(Text, "PERF_FIR_HW accepted=%d produced=%d", Accepted, Produced) == 2) begin
                assert (Accepted == Samples && Produced == Samples) else $fatal(1, "FIR hardware counters mismatch");
                FirCountsGood = 1;
            end
            if ($sscanf(Text, "PERF_DMA_HW bytes=%d readbeats=%d writebeats=%d", Bytes, Rbeats, Wbeats) == 3) begin
                assert (Bytes == Samples * 2 && Rbeats == Samples / 2 && Wbeats == Samples / 2)
                    else $fatal(1, "DMA hardware counters mismatch");
                DmaCountsGood = 1;
            end
            if (Contains(Text, "PERF_DMA_PIPE cycles=")) begin
                assert (Contains(Text,$sformatf("fir_in_handshakes=%0d ",Samples)) &&
                        Contains(Text,$sformatf("fir_out_handshakes=%0d ",Samples)))
                    else $fatal(1,"DMA detailed counters leaked a previous run");
            end
            if ($sscanf(Text, "%d,%d,%d", Index, InputValue, OutputValue) == 3) begin
                assert (Index == Rows && InputValue == InputSample(Index) && OutputValue == ExpectedSample(Index))
                    else $fatal(1, "BRAM CSV mismatch index=%0d got=%0d expected=%0d", Index, OutputValue, ExpectedSample(Index));
                Rows++;
            end
            if (Text == $sformatf("SUMMARY,%0d,avg%0d,%08x,%08x\r\n", Samples, AverageLength, InputHash, OutputHash)) SummaryGood = 1;
            if ($sscanf(Text,"PERF_COPY_HW bits=%d bytes=%d cycles=%d readbeats=%d writebeats=%d cpu_cycles=%d clock_hz=%d",Bits,Bytes,Cycles,Rbeats,Wbeats,CpuCycles,Hertz)==7) begin
                assert (Bits==WideDataBits && Bytes==CopyBytes && Rbeats==CopyBytes/(WideDataBits/8) &&
                        Wbeats==Rbeats && Cycles>0 && CpuCycles>0 && Hertz==DataClockHz)
                    else $fatal(1,"copy command statistics mismatch");
                DmaCountsGood=1;
            end
            if (Text=="BRAM COPY PASS\r\n") Finished=1;
            if (Text == "BRAM FIR PASS\r\n") Finished = 1;
            if (Contains(Text, "ERR ") || Contains(Text, "FAIL")) $fatal(1, "Firmware reported: %s", Text);
        end
    endtask

    initial begin : SerialCapture
        logic [7:0] ByteValue;
        Line = "";
        Capture = "";
        forever begin
            @(negedge UartTx);
            repeat (BitCycles + BitCycles / 2) @(posedge DataClk);
            for (int BitIndex = 0; BitIndex < 8; BitIndex++) begin
                ByteValue[BitIndex] = UartTx;
                repeat (BitCycles) @(posedge DataClk);
            end
            assert (UartTx) else $fatal(1, "UART stop bit mismatch");
            Line = {Line, string'(ByteValue)};
            Capture = {Capture, string'(ByteValue)};
            if (ByteValue == 10) begin CheckLine(Line); Line = ""; end
        end
    end
    task automatic Send(input string Text);
        logic [7:0] ByteValue;
        for (int Index = 0; Index < Text.len(); Index++) begin
            ByteValue = Text.getc(Index);
            @(negedge DataClk); UartRx = 0;
            repeat (BitCycles) @(negedge DataClk);
            for (int BitIndex = 0; BitIndex < 8; BitIndex++) begin
                UartRx = ByteValue[BitIndex];
                repeat (BitCycles) @(negedge DataClk);
            end
            UartRx = 1;
            repeat (BitCycles) @(negedge DataClk);
        end
    endtask

    // 只统计本次 DMA 数据搬运，CPU 填充、UART 打印和读回不进入这个窗口。
    always @(posedge DataClk) begin
        Ticks++;
        if (ResetN) begin
            if (CopyOnly) begin
            if (DmaWideRequest.ArValid && DmaWideResponse.ArReady && Dut.USoc.UDma.WideActive && !Measured && !Measuring) begin
                FirstCycle = Ticks;
                Measuring = 1;
            end
            if (Measuring) begin
                if (DmaWideResponse.RValid && DmaWideRequest.RReady) ReadBeats++;
                if (DmaWideRequest.WValid && DmaWideResponse.WReady) WriteBeats++;
                if (DmaWideResponse.RValid && DmaWideRequest.RReady && DmaWideRequest.WValid && DmaWideResponse.WReady) OverlapCycles++;
                if (DmaWideResponse.BValid && DmaWideRequest.BReady && WriteBeats == CopyBytes/(WideDataBits/8)) begin
                    WindowCycles = Ticks - FirstCycle + 1;
                    Measuring = 0;
                    Measured = 1;
                end
            end
            end else begin
            if (MemoryRequest.ArValid && MemoryResponse.ArReady && Dut.USoc.UDma.PipeMode && !Measured && !Measuring) begin
                FirstCycle = Ticks;
                Measuring = 1;
            end
            if (Measuring) begin
                if (MemoryResponse.RValid && MemoryRequest.RReady) ReadBeats++;
                if (MemoryRequest.WValid && MemoryResponse.WReady) WriteBeats++;
                if (MemoryResponse.RValid && MemoryRequest.RReady && MemoryRequest.WValid && MemoryResponse.WReady) OverlapCycles++;
                if (MemoryResponse.BValid && MemoryRequest.BReady && WriteBeats == Samples / 2) begin
                    WindowCycles = Ticks - FirstCycle + 1;
                    Measuring = 0;
                    Measured = 1;
                end
            end
            end
            assert (!Lockup && !BusError) else $fatal(1, "CPU lockup or bus error");
        end
    end

    initial begin
        integer CaptureFile;
        string CapturePath;
        InputHash = 32'h811c9dc5;
        OutputHash = 32'h811c9dc5;
        for (int Index = 0; Index < Samples; Index++) begin
            InputHash = HashSample(InputHash, InputSample(Index));
            OutputHash = HashSample(OutputHash, ExpectedSample(Index));
        end
        repeat (16) @(negedge CpuClk);
        ResetN = 1;
        wait (HelpReady);
        for (int Run=0; Run<Repeats; Run++) begin
            SquareReady=0; FilterReady=0; Finished=0;
            FirCountsGood=0; DmaCountsGood=0; SummaryGood=0;
            Rows=0; ReadBeats=0; WriteBeats=0; OverlapCycles=0;
            Measuring=0; Measured=0;
        if (CopyOnly) begin
            Send($sformatf("copy %0d\r\n",CopyBytes));
            wait (Finished);
            wait (Mailbox==32'h534d4f4b);
            assert (InfoGood && DmaCountsGood && Measured &&
                    ReadBeats==CopyBytes/(WideDataBits/8) && WriteBeats==ReadBeats && OverlapCycles>0)
                else $fatal(1,"copy command failed to exercise actual wide DMA");
        end else begin
        Send($sformatf("square %0d %0d %0d\r\n", Amplitude, HalfPeriod, Samples));
        wait (SquareReady);
        Send(AverageLength == 9 ? "filter avg9\r\n" : $sformatf("filter avg %0d\r\n",AverageLength));
        wait (FilterReady);
        Send(Quiet ? "start quiet\r\n" : "start\r\n");
        wait (Finished);
        wait (Mailbox == 32'h534d4f4b);
        assert (InfoGood && FirCountsGood && DmaCountsGood && Measured && Mailbox == 32'h534d4f4b)
            else $fatal(1, "Missing firmware information info=%0d fir=%0d dma=%0d measured=%0d", InfoGood, FirCountsGood, DmaCountsGood, Measured);
        assert (Quiet ? SummaryGood : Rows == Samples) else $fatal(1, "Output validation incomplete");
        assert (ReadBeats == Samples / 2 && WriteBeats == Samples / 2) else $fatal(1, "Payload beat count mismatch");
        // FIR延迟改变R/W相位；用总周期预算检查流水，独立copy另行检查读写同时握手。
        if (Samples >= 1024) assert (WindowCycles <= Samples*5/4+64)
            else $fatal(1,"FIR pipeline exceeded scalar cycle budget cycles=%0d",WindowCycles);
        end
        end
        if (CopyOnly)
            $display("PERF_UART_COPY bits=%0d bytes=%0d cycles=%0d runs=%0d data_hz=%0d",WideDataBits,CopyBytes,WindowCycles,Repeats,DataClockHz);
        else $display("PERF_BRAM_SYSTEM samples=%0d cycles=%0d read_beats=%0d write_beats=%0d overlap=%0d cpu_hz=72000000 data_hz=%0d", Samples, WindowCycles, ReadBeats, WriteBeats, OverlapCycles, DataClockHz);
        if ($value$plusargs("CAPTURE=%s", CapturePath)) begin
            CaptureFile = $fopen(CapturePath, "w");
            $fwrite(CaptureFile, "%s", Capture); $fclose(CaptureFile);
        end
        $display("BRAM FIR SYSTEM PASS samples=%0d rows=%0d quiet=%0d", Samples, Rows, Quiet);
        $finish;
    end
    initial begin
        #1000000000;
        $fatal(1, "BRAM firmware timeout help=%0d rows=%0d mailbox=%h line=%s", HelpReady, Rows, Mailbox, Line);
    end
endmodule

`default_nettype wire
