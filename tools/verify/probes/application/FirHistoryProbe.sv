`default_nettype none

// Storage experiment only: this is not a replacement for FirContext. Both
// variants expose one synchronous read and one full-window write per cycle.
// It measures storage packing without FIR arithmetic, forwarding or control.
module FirHistoryProbe #(
    parameter bit UseBram = 1'b0
) (
    input  logic                  Clk,
    input  logic        [4:0]      ReadEnable,
    input  logic        [4:0]      WriteEnable,
    input  logic        [2:0]      ReadContext,
    input  logic        [2:0]      WriteContext,
    input  logic        [639:0]    WriteData [0:4],
    output logic        [639:0]    ReadData [0:4]
);
    for (genvar Segment = 0; Segment < 5; Segment++) begin : GSegment
        localparam int unsigned Taps = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 1;
        localparam int unsigned Contexts = Segment < 3 ? 8 : 4;
        localparam int unsigned AddressWidth = $clog2(Contexts);
        localparam int unsigned DataWidth = 16*Taps;
        logic [DataWidth-1:0] ReadWord;
        wire [AddressWidth-1:0] ReadAddress = AddressWidth'(ReadContext);
        wire [AddressWidth-1:0] WriteAddress = AddressWidth'(WriteContext);

        assign ReadData[Segment] = {{(640-DataWidth){1'b0}}, ReadWord};
        if (UseBram && Taps > 1) begin : GBlock
            (* ram_style = "block" *) logic [DataWidth-1:0] History [0:Contexts-1];
            always_ff @(posedge Clk) begin
                if (WriteEnable[Segment])
                    History[WriteAddress] <= WriteData[Segment][DataWidth-1:0];
                if (ReadEnable[Segment])
                    ReadWord <= History[ReadAddress];
            end
        end else begin : GDistributed
            for (genvar Tap = 0; Tap < Taps; Tap++) begin : GTap
                (* ram_style = "distributed" *) logic [15:0] History [0:Contexts-1];
                always_ff @(posedge Clk) begin
                    if (WriteEnable[Segment])
                        History[WriteAddress] <= WriteData[Segment][16*Tap+:16];
                    if (ReadEnable[Segment])
                        ReadWord[16*Tap+:16] <= History[ReadAddress];
                end
            end
        end
    end
endmodule

`default_nettype wire
