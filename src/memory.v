`timescale 1ns/1ps

// Registered read and write, both on posedge clock.
// Memory depth = 2^ADDRESS_WIDTH entries, each BLOCK_SIZE bits wide.

module memory
  #(
    parameter ADDRESS_WIDTH = 18,    // 2^18 = 262 144 block-sized entries
    parameter BLOCK_SIZE    = 256,   // bits per entry (8 words x 32 b)
    parameter FILE          = ""     // hex init file; leave "" to zero-init
  )
  (
    input  wire                      clock,
    input  wire [BLOCK_SIZE-1:0]     din,
    input  wire [ADDRESS_WIDTH-1:0]  address,
    input  wire                      rden,
    input  wire                      wren,
    output reg  [BLOCK_SIZE-1:0]     dout
  );

  localparam DEPTH = 1 << ADDRESS_WIDTH;  // 262 144

  reg [BLOCK_SIZE-1:0] mem [0:DEPTH-1];

  integer i;

  initial begin
    if (FILE != "")
      $readmemh(FILE, mem);
    else
      for (i = 0; i < DEPTH; i = i + 1)
        mem[i] = {BLOCK_SIZE{1'b0}};
  end

  // Write port
  always @(posedge clock) begin
    if (wren)
      mem[address] <= din;
  end

  // Read port (registered — 1-cycle latency)
  always @(posedge clock) begin
    if (rden)
      dout <= mem[address];
  end

endmodule
