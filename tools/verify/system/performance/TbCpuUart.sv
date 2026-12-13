/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

module TbCpuUart #(
    parameter bit SplitClock = 1'b0,
    parameter string UartImage = "workspace/performance/firmware/firmware-uart.hex"
);
    logic          ACLK = 1'b0, ARESETn = 1'b0;
    logic          UartTxPin;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError;
    logic          MemoryAwValid, MemoryAwReady; logic [31:0] MemoryAwAddr; logic [2:0] MemoryAwSize; logic [1:0] MemoryAwBurst; logic [7:0] MemoryAwLen;
    logic          MemoryWValid, MemoryWReady; logic [31:0] MemoryWData; logic MemoryWLast; logic MemoryBValid, MemoryBReady; logic [1:0] MemoryBResp;
    logic          MemoryArValid, MemoryArReady; logic [31:0] MemoryArAddr; logic [2:0] MemoryArSize; logic [1:0] MemoryArBurst; logic [7:0] MemoryArLen;
    logic          MemoryRValid, MemoryRReady; logic [31:0] MemoryRData; logic [1:0] MemoryRResp; logic MemoryRLast;
    localparam int BitCycles = 16; // firmware programs BAUD_DIV=0
    localparam string Expected = "M0 UART\n";
    localparam int ExpectedLen = 8;

    logic DataClock = 1'b0;
    always #5 DataClock = ~DataClock;
    always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
    wire PeripheralClock = SplitClock ? DataClock : ACLK;
    CpuSystem #(.SplitClock(SplitClock), .ProgramHex(UartImage)) Dut (
        .WideRequest(), .WideResponse('0),
        .DataClk(PeripheralClock), .DataResetN(ARESETn),
        .ACLK(ACLK), .ARESETn(ARESETn),
        .CpuResetN(1'b1), .UartRxPin(1'b1),
        .DebugMailbox(MailboxValue),
        .DebugLockup(Lockup), .DebugBusError(BusError), .UartTxPin(UartTxPin),
        .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady), .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize), .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen), .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady), .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast), .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp), .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady), .MemoryArAddr(MemoryArAddr), .MemoryArSize(MemoryArSize), .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen), .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady), .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast)
    );
    assign MemoryAwReady=1'b0; assign MemoryWReady=1'b0; assign MemoryBValid=1'b0; assign MemoryBResp=2'b11; assign MemoryArReady=1'b0; assign MemoryRValid=1'b0; assign MemoryRData=32'd0; assign MemoryRResp=2'b11; assign MemoryRLast=1'b1;

    integer        Errors = 0;
    integer        Decoded = 0;
    logic   [7:0]  Received;

    task automatic Fail(input string Message);
        begin Errors = Errors + 1; $display("[FAIL] %s", Message); end
    endtask

    task automatic ReceiveByte(output logic [7:0] Value);
        integer        I;
        begin
            @(negedge UartTxPin);
            repeat (BitCycles / 2) @(posedge PeripheralClock);
            if (UartTxPin !== 1'b0) Fail("UART start bit");
            Value = 8'd0;
            for (I = 0; I < 8; I = I + 1) begin
                repeat (BitCycles) @(posedge PeripheralClock);
                Value[I] = UartTxPin;
            end
            repeat (BitCycles) @(posedge PeripheralClock);
            if (UartTxPin !== 1'b1) Fail("UART stop bit");
        end
    endtask

    initial begin : ResetAndDecode
        integer        I;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK); ARESETn = 1'b1;
        for (I = 0; I < ExpectedLen; I = I + 1) begin
            ReceiveByte(Received);
            if (Received !== Expected[I])
                Fail($sformatf("UART byte %0d expected 0x%02x got 0x%02x",
                               I, Expected[I], Received));
            else
                $display("[UART] byte[%0d]=0x%02x", I, Received);
            Decoded = Decoded + 1;
        end
        if (Errors != 0)
            $fatal(1, "Cortex-M0 UART TX smoke failures=%0d decoded=%0d", Errors, Decoded);
        $display("[PASS] Cortex-M0 UART TX smoke decoded %0d bytes", Decoded);
        $finish;
    end

    initial begin
        repeat (200000) @(posedge ACLK);
        $fatal(1, "UART smoke timeout decoded=%0d errors=%0d txd=%b",
               Decoded, Errors, UartTxPin);
    end

    always @(posedge ACLK) begin
        if (Lockup) $fatal(1, "Cortex-M0 LOCKUP during UART smoke");
        if (BusError) $fatal(1, "Cortex-M0 bus error during UART smoke");
    end
endmodule

`default_nettype wire
