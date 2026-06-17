`timescale 1ns/1ps

module cache_controller
  #(
    parameter BLOCK_SIZE    = 256,
    parameter ADDRESS_WIDTH = 21,
    parameter INDEX_WIDTH   = 8,
    parameter TAG_WIDTH     = 10,
    parameter OFFSET_WIDTH  = 3,
    parameter WORD_SIZE     = 32,
    parameter NBLOCKS       = 1024,
    parameter NWAYS         = 4
)
   (
    input wire                                  clock,
    input wire                                  rst_n,
    input wire [ADDRESS_WIDTH - 1:0]            caddress,
    input wire [WORD_SIZE - 1:0]                cdin,
    input wire [BLOCK_SIZE - 1:0]               mdin,
    input wire                                  rden,
    input wire                                  wren,
    output wire                                 hit,
    output reg  [WORD_SIZE - 1:0]               cdout,
    output reg  [BLOCK_SIZE - 1:0]              mdout,
    output reg  [TAG_WIDTH + INDEX_WIDTH - 1:0] maddress,
    output reg                                  mrden,
    output reg                                  mwren
    );

   localparam STATE_IDLE       = 3'd0;
   localparam STATE_READ_HIT   = 3'd1;
   localparam STATE_READ_MISS  = 3'd2;
   localparam STATE_WRITE_HIT  = 3'd3;
   localparam STATE_WRITE_MISS = 3'd4;
   localparam STATE_REPLACE    = 3'd5;
   localparam STATE_FETCH      = 3'd6;
   localparam STATE_FILL       = 3'd7;

   localparam NSETS            = NBLOCKS / NWAYS;   // 256

   localparam TAG_MSB           = 20;
   localparam TAG_LSB           = 11;
   localparam INDEX_MSB         = 10;
   localparam INDEX_LSB         = 3;
   localparam BLOCK_OFFSET_MSB  = 2;
   localparam BLOCK_OFFSET_LSB  = 0;

   reg [2:0] current_state, next_state;

   // Cache storage: [set][way]
   reg                    cache_valid [0:NSETS-1][0:NWAYS-1];
   reg                    cache_dirty [0:NSETS-1][0:NWAYS-1];
   reg [TAG_WIDTH-1:0]    cache_tag   [0:NSETS-1][0:NWAYS-1];
   reg [BLOCK_SIZE-1:0]   cache_mem   [0:NSETS-1][0:NWAYS-1];
   // LRU rank: 0 = MRU, NWAYS-1 = LRU (victim when all ways valid)
   reg [1:0]              cache_lru   [0:NSETS-1][0:NWAYS-1];

   reg [ADDRESS_WIDTH-1:0]  req_addr;
   reg                      req_read;
   reg                      req_write;
   reg [WORD_SIZE-1:0]      req_wdata;
   reg [1:0]                req_victim_way;

   wire [ADDRESS_WIDTH-1:0]  active_addr;
   wire [INDEX_WIDTH-1:0]    active_index;
   wire [TAG_WIDTH-1:0]      active_tag;
   wire [OFFSET_WIDTH-1:0]   active_offset;

   reg        lookup_hit;
   reg [1:0]  hit_way;
   reg [1:0]  victim_way;

   // Word read/write helpers (Verilog-2001 functions)
   function [WORD_SIZE-1:0] block_get_word;
      input [BLOCK_SIZE-1:0]    block;
      input [OFFSET_WIDTH-1:0]  word_offset;
      block_get_word = block[32 * word_offset +: WORD_SIZE];
   endfunction

   function [BLOCK_SIZE-1:0] block_set_word;
      input [BLOCK_SIZE-1:0]    block;
      input [OFFSET_WIDTH-1:0]  word_offset;
      input [WORD_SIZE-1:0]     word;
      reg   [BLOCK_SIZE-1:0]    result;
      begin
         result = block;
         result[32 * word_offset +: WORD_SIZE] = word;
         block_set_word = result;
      end
   endfunction

   assign active_addr   = (current_state == STATE_IDLE) ? caddress : req_addr;
   assign active_index  = active_addr[INDEX_MSB:INDEX_LSB];
   assign active_tag    = active_addr[TAG_MSB:TAG_LSB];
   assign active_offset = active_addr[BLOCK_OFFSET_MSB:BLOCK_OFFSET_LSB];

   assign hit = lookup_hit;

   wire [WORD_SIZE-1:0] read_data;
   assign read_data = block_get_word(cache_mem[active_index][hit_way], active_offset);

   // Hit detection and victim selection
   integer w;

   always @(*) begin : LOOKUP
      lookup_hit = 1'b0;
      hit_way    = 2'd0;
      victim_way = 2'd0;

      // Scan all ways for a tag match
      for (w = 0; w < NWAYS; w = w + 1) begin
         if (cache_valid[active_index][w] &&
             (cache_tag[active_index][w] == active_tag)) begin
            lookup_hit = 1'b1;
            hit_way    = w[1:0];
         end
      end

      // Default victim: way with LRU rank 3
      for (w = 0; w < NWAYS; w = w + 1) begin
         if (cache_lru[active_index][w] == 2'd3)
            victim_way = w[1:0];
      end

      // Prefer an invalid way; iterate high→low so way 0 wins
      for (w = NWAYS - 1; w >= 0; w = w - 1) begin
         if (!cache_valid[active_index][w])
            victim_way = w[1:0];
      end
   end

   always @(*) begin
      next_state = current_state;
      cdout    = {WORD_SIZE{1'b0}};
      mdout    = {BLOCK_SIZE{1'b0}};
      maddress = {(TAG_WIDTH + INDEX_WIDTH){1'b0}};
      mrden    = 1'b0;
      mwren    = 1'b0;

      case (current_state)
         STATE_IDLE: begin
            if (rden && lookup_hit)
               next_state = STATE_READ_HIT;
            else if (rden)
               next_state = STATE_READ_MISS;
            else if (wren && lookup_hit)
               next_state = STATE_WRITE_HIT;
            else if (wren)
               next_state = STATE_WRITE_MISS;
         end

         STATE_READ_HIT: begin
            cdout      = read_data;
            next_state = STATE_IDLE;
         end

         STATE_READ_MISS: begin
            if (cache_dirty[active_index][req_victim_way])
               next_state = STATE_REPLACE;
            else
               next_state = STATE_FETCH;
         end

         STATE_WRITE_MISS: begin
            if (cache_dirty[active_index][req_victim_way])
               next_state = STATE_REPLACE;
            else
               next_state = STATE_FETCH;
         end

         STATE_REPLACE: begin
            mwren    = 1'b1;
            maddress = {cache_tag[active_index][req_victim_way], active_index};
            mdout    = cache_mem[active_index][req_victim_way];
            next_state = STATE_FETCH;
         end

         STATE_FETCH: begin
            mrden    = 1'b1;
            maddress = {active_tag, active_index};
            next_state = STATE_FILL;
         end

         STATE_FILL: begin
            if (req_read)
               next_state = STATE_READ_HIT;
            else if (req_write)
               next_state = STATE_WRITE_HIT;
            else
               next_state = STATE_IDLE;
         end

         STATE_WRITE_HIT: begin
            next_state = STATE_IDLE;
         end

         default: begin
            next_state = STATE_IDLE;
         end
      endcase
   end

   integer k, aw;

   initial begin
      for (k = 0; k < NSETS; k = k + 1) begin
         for (aw = 0; aw < NWAYS; aw = aw + 1) begin
            cache_valid[k][aw] = 1'b0;
            cache_dirty[k][aw] = 1'b0;
            cache_tag  [k][aw] = {TAG_WIDTH{1'b0}};
            cache_mem  [k][aw] = {BLOCK_SIZE{1'b0}};
            cache_lru  [k][aw] = aw[1:0];
         end
      end
   end

   always @(posedge clock) begin
      if (!rst_n) begin
         current_state  <= STATE_IDLE;
         req_read       <= 1'b0;
         req_write      <= 1'b0;
         req_victim_way <= 2'd0;
         for (k = 0; k < NSETS; k = k + 1) begin
            for (aw = 0; aw < NWAYS; aw = aw + 1) begin
               cache_valid[k][aw] <= 1'b0;
               cache_dirty[k][aw] <= 1'b0;
               cache_tag  [k][aw] <= {TAG_WIDTH{1'b0}};
               cache_mem  [k][aw] <= {BLOCK_SIZE{1'b0}};
               cache_lru  [k][aw] <= aw[1:0];
            end
         end
      end else begin
         current_state <= next_state;

         if (current_state == STATE_IDLE && (rden || wren)) begin
            req_addr       <= caddress;
            req_read       <= rden;
            req_write      <= wren;
            req_wdata      <= cdin;
            req_victim_way <= victim_way;
         end

         if (current_state == STATE_FILL) begin
            cache_mem  [active_index][req_victim_way] <= mdin;
            cache_tag  [active_index][req_victim_way] <= active_tag;
            cache_valid[active_index][req_victim_way] <= 1'b1;
            cache_dirty[active_index][req_victim_way] <= 1'b0;
            // Promote filled way to MRU
            for (aw = 0; aw < NWAYS; aw = aw + 1) begin
               if (cache_lru[active_index][aw] < cache_lru[active_index][req_victim_way])
                  cache_lru[active_index][aw] <= cache_lru[active_index][aw] + 2'd1;
            end
            cache_lru[active_index][req_victim_way] <= 2'd0;
         end

         if (current_state == STATE_WRITE_HIT) begin
            cache_mem  [active_index][hit_way] <=
               block_set_word(cache_mem[active_index][hit_way], active_offset, req_wdata);
            cache_dirty[active_index][hit_way] <= 1'b1;
            // Promote written way to MRU
            for (aw = 0; aw < NWAYS; aw = aw + 1) begin
               if (cache_lru[active_index][aw] < cache_lru[active_index][hit_way])
                  cache_lru[active_index][aw] <= cache_lru[active_index][aw] + 2'd1;
            end
            cache_lru[active_index][hit_way] <= 2'd0;
         end

         if (current_state == STATE_READ_HIT) begin
            // Promote read way to MRU
            for (aw = 0; aw < NWAYS; aw = aw + 1) begin
               if (cache_lru[active_index][aw] < cache_lru[active_index][hit_way])
                  cache_lru[active_index][aw] <= cache_lru[active_index][aw] + 2'd1;
            end
            cache_lru[active_index][hit_way] <= 2'd0;
         end

         if (current_state == STATE_REPLACE)
            cache_dirty[active_index][req_victim_way] <= 1'b0;
      end
   end

endmodule
