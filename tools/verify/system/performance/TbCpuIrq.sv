/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

module TbCpuIrq #(
    parameter bit SplitClock = 1'b0,
    parameter string IrqImage = "workspace/performance/firmware/firmware-irq.hex"
);
    logic          ACLK = 1'b0, ARESETn = 1'b0;
    logic          UartTxPin;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError;
    logic          MemoryAwValid, MemoryAwReady; logic [31:0] MemoryAwAddr; logic [2:0] MemoryAwSize; logic [1:0] MemoryAwBurst; logic [7:0] MemoryAwLen;
    logic          MemoryWValid, MemoryWReady; logic [31:0] MemoryWData; logic MemoryWLast; logic MemoryBValid, MemoryBReady; logic [1:0] MemoryBResp;
    logic          MemoryArValid, MemoryArReady; logic [31:0] MemoryArAddr; logic [2:0] MemoryArSize; logic [1:0] MemoryArBurst; logic [7:0] MemoryArLen;
    logic          MemoryRValid, MemoryRReady; logic [31:0] MemoryRData; logic [1:0] MemoryRResp; logic MemoryRLast;
    localparam logic [31:0] IrqPass = 32'h49525150;
    localparam logic [31:0] IrqFail = 32'h49525146;

    logic DataClock = 1'b0;
    always #5 DataClock = ~DataClock;
    always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
    wire PeripheralClock = SplitClock ? DataClock : ACLK;

    CpuSystem #(.SplitClock(SplitClock), .ProgramHex(IrqImage)) Dut (
        .WideRequest(), .WideResponse('0),
        .DataClk(PeripheralClock), .DataResetN(ARESETn),
        .ACLK(ACLK), .ARESETn(ARESETn),
        .CpuResetN(1'b1), .UartRxPin(1'b1),
        .DebugMailbox(MailboxValue),
        .DebugLockup(Lockup), .DebugBusError(BusError), .UartTxPin(UartTxPin), .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady), .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize), .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen), .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady), .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast), .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp), .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady), .MemoryArAddr(MemoryArAddr), .MemoryArSize(MemoryArSize), .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen), .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady), .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast)
    );
    assign MemoryAwReady=1'b0; assign MemoryWReady=1'b0; assign MemoryBValid=1'b0; assign MemoryBResp=2'b11; assign MemoryArReady=1'b0; assign MemoryRValid=1'b0; assign MemoryRData=32'd0; assign MemoryRResp=2'b11; assign MemoryRLast=1'b1;

    integer        Cycles;
    initial begin
        bit            Passed;
        Passed = 1'b0;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK); ARESETn = 1'b1;
        for (Cycles = 0; Cycles < 300000; Cycles = Cycles + 1) begin
            @(posedge ACLK);
            if (MailboxValue === IrqPass) begin
                $display("[PASS] Cortex-M0 DMA IRQ smoke mailbox=0x%08x cycles=%0d",
                         MailboxValue, Cycles);
                Passed = 1'b1;
                break;
            end
            if (MailboxValue === IrqFail)
                $fatal(1, "Cortex-M0 DMA IRQ firmware reported failure at cycle %0d", Cycles);
            if (Lockup)
                $fatal(1, "Cortex-M0 LOCKUP during DMA IRQ smoke");
            if (BusError)
                $fatal(1, "Cortex-M0 bus error during DMA IRQ smoke");
        end
        if (!Passed)
            $fatal(1, "Cortex-M0 DMA IRQ smoke timeout mailbox=0x%08x", MailboxValue);
        $finish;
    end
endmodule

`default_nettype wire
