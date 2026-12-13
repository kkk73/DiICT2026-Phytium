`default_nettype none

// 同一BRAM保存启动代码和应用。AXI包装禁止写启动区，不在复位时清应用RAM。
module ProgramStore #(
    parameter int unsigned MemBytes = 16384,
    parameter string HexFile = "",
    parameter int unsigned Words = MemBytes / 4
) (
    input  logic                     ACLK,
    input  logic                     RdEn,
    input  logic [$clog2(Words)-1:0] RdAddr,
    output logic [31:0]              RdDataLocal,
    input  logic [3:0]               WrMask,
    input  logic [$clog2(Words)-1:0] WrAddr,
    input  logic [31:0]              WrData
);
`ifdef DIICT_FPGA_XILINX
    xpm_memory_sdpram #(
        .ADDR_WIDTH_A($clog2(Words)), .ADDR_WIDTH_B($clog2(Words)),
        .AUTO_SLEEP_TIME(0), .BYTE_WRITE_WIDTH_A(8), .CLOCKING_MODE("common_clock"),
        .ECC_MODE("no_ecc"), .MEMORY_INIT_FILE(HexFile), .MEMORY_INIT_PARAM(""),
        .MEMORY_OPTIMIZATION("false"), .MEMORY_PRIMITIVE("block"),
        .MEMORY_SIZE(MemBytes*8), .MESSAGE_CONTROL(0), .READ_DATA_WIDTH_B(32),
        .READ_LATENCY_B(1), .READ_RESET_VALUE_B("0"), .RST_MODE_B("SYNC"),
        .SIM_ASSERT_CHK(0), .USE_MEM_INIT(1), .WAKEUP_TIME("disable_sleep"),
        .WRITE_DATA_WIDTH_A(32), .WRITE_MODE_B("read_first")
    ) URam (
        .clka(ACLK), .clkb(ACLK), .ena(|WrMask), .enb(RdEn),
        .wea(WrMask), .addra(WrAddr), .dina(WrData), .addrb(RdAddr),
        .doutb(RdDataLocal), .rstb(1'b0), .regceb(1'b1), .sleep(1'b0),
        .injectsbiterra(1'b0), .injectdbiterra(1'b0), .sbiterrb(), .dbiterrb()
    );
`else
    logic [31:0] Mem [0:Words-1];
    logic [7:0] Image [0:MemBytes-1];
    initial begin
        for (int Index = 0; Index < MemBytes; Index++) Image[Index] = 0;
        if (HexFile != "") $readmemh(HexFile, Image);
        for (int Index = 0; Index < Words; Index++)
            Mem[Index] = {Image[Index*4+3], Image[Index*4+2], Image[Index*4+1], Image[Index*4]};
    end
    always_ff @(posedge ACLK) begin
        if (RdEn) RdDataLocal <= Mem[RdAddr];
        for (int Lane = 0; Lane < 4; Lane++)
            if (WrMask[Lane]) Mem[WrAddr][Lane*8 +: 8] <= WrData[Lane*8 +: 8];
    end
`endif
endmodule
`default_nettype wire
