`timescale 1ns/1ps

// ─────────────────────────────────────────────────────────────────────────────
// Testbench for cache_controller + memory
//
// KEY DESIGN RULE
//   • Inputs are always driven at NEGEDGE (mid-cycle).
//     This guarantees the always @(posedge clock) block inside the DUT sees
//     stable values — no race between testbench and DUT at the same edge.
//   • State is sampled at the NEXT NEGEDGE, after the posedge NBA updates
//     have settled.  polling via a while loop is safer than wait().
// ─────────────────────────────────────────────────────────────────────────────

module tb_cache;

   // ── Match the DUT's state localparams exactly ─────────────────
   localparam S_IDLE       = 3'd0;
   localparam S_READ_HIT   = 3'd1;
   localparam S_READ_MISS  = 3'd2;
   localparam S_WRITE_HIT  = 3'd3;
   localparam S_WRITE_MISS = 3'd4;
   localparam S_REPLACE    = 3'd5;
   localparam S_FETCH      = 3'd6;
   localparam S_FILL       = 3'd7;

   // ── Clock ──────────────────────────────────────────────────────
   reg clock;
   reg rst_n;
   always #5 clock = ~clock;      // 100 MHz, period = 10 ns

   // ── CPU-side signals ───────────────────────────────────────────
   reg  [20:0] caddress;
   reg  [31:0] cdin;
   reg         rden, wren;
   wire        hit;
   wire [31:0] cdout;

   // ── Memory-side signals ────────────────────────────────────────
   wire [255:0] mdin, mdout;
   wire  [17:0] maddress;
   wire         mrden, mwren;

   // ── DUT ────────────────────────────────────────────────────────
   cache_controller #(
      .BLOCK_SIZE(256), .ADDRESS_WIDTH(21), .INDEX_WIDTH(8),
      .TAG_WIDTH(10),   .OFFSET_WIDTH(3),   .WORD_SIZE(32),
      .NBLOCKS(1024),   .NWAYS(4)
   ) dut (
      .clock(clock), .rst_n(rst_n),
      .caddress(caddress), .cdin(cdin), .mdin(mdin),
      .rden(rden), .wren(wren),
      .hit(hit), .cdout(cdout),
      .mdout(mdout), .maddress(maddress), .mrden(mrden), .mwren(mwren)
   );

   // ── Main memory ────────────────────────────────────────────────
   memory #(.ADDRESS_WIDTH(18), .BLOCK_SIZE(256)) mem (
      .clock(clock), .din(mdout), .address(maddress),
      .rden(mrden), .wren(mwren), .dout(mdin)
   );

   // ── Per-task result storage ────────────────────────────────────
   reg        cap_hit;
   reg [31:0] cap_cdout;

   // ── READ task ──────────────────────────────────────────────────
   // Timeline:
   //   negedge t0 : drive rden=1, sample 'hit' while FSM is still IDLE
   //   posedge t1 : DUT sees rden=1, FSM latches request, moves to READ_HIT
   //                or READ_MISS
   //   negedge t1 : clear rden, begin polling current_state
   //   negedge tN : FSM in READ_HIT → cdout is valid right now
   //   negedge t(N+1): FSM back in IDLE, task done
   task do_read;
      input [20:0] addr;
      begin
         // ---- negedge t0: present request ----
         @(negedge clock);
         caddress = addr;
         rden     = 1;
         wren     = 0;
         #1;                  // let combinatorial (LOOKUP) settle
         cap_hit = hit;       // true hit/miss — sampled while FSM is in IDLE

         // ---- negedge t1: posedge has passed, FSM advanced ----
         @(negedge clock);
         rden = 0;

         // ---- poll negedge-by-negedge until READ_HIT ----
         while (dut.current_state !== S_READ_HIT)
            @(negedge clock);

         // cdout is driven combinatorially while current_state == READ_HIT
         cap_cdout = cdout;

         // ---- one more negedge: FSM returns to IDLE ----
         @(negedge clock);

         $display("READ   addr=0x%05h | hit=%b | cdout=0x%08h",
                  addr, cap_hit, cap_cdout);
      end
   endtask

   // ── WRITE task ─────────────────────────────────────────────────
   // Same timing discipline. We wait for WRITE_HIT (where the cache
   // array is updated by the sequential block on that posedge).
   task do_write;
      input [20:0] addr;
      input [31:0] data;
      begin
         @(negedge clock);
         caddress = addr;
         cdin     = data;
         wren     = 1;
         rden     = 0;
         #1;
         cap_hit = hit;

         @(negedge clock);
         wren = 0;

         while (dut.current_state !== S_WRITE_HIT)
            @(negedge clock);

         @(negedge clock);   // FSM back to IDLE

         $display("WRITE  addr=0x%05h | hit=%b | data=0x%08h",
                  addr, cap_hit, data);
      end
   endtask

   // ── Address reference (21-bit word address) ───────────────────
   //   bits [20:11] = TAG (10 b)
   //   bits [10: 3] = INDEX (8 b)
   //   bits [ 2: 0] = OFFSET (3 b)
   //
   //   TAG=0, INDEX=0, OFFSET=k  →  addr = k           (0x00000 … 0x00007)
   //   TAG=0, INDEX=1, OFFSET=0  →  addr = 1<<3  = 8   (0x00008)
   //   TAG=1, INDEX=0, OFFSET=0  →  addr = 1<<11 = 2048 (0x00800)
   //   TAG=2, INDEX=0, OFFSET=0  →  addr = 2<<11 = 4096 (0x01000)
   //   TAG=3, INDEX=0, OFFSET=0  →  addr = 3<<11 = 6144 (0x01800)
   //   TAG=4, INDEX=0, OFFSET=0  →  addr = 4<<11 = 8192 (0x02000)

   // ── Stimulus ───────────────────────────────────────────────────
   initial begin
      $dumpfile("tb_cache.vcd");
      $dumpvars(0, tb_cache);

      clock    = 0;
      rst_n    = 0;
      caddress = 0; cdin = 0; rden = 0; wren = 0;

      repeat(4) @(negedge clock);
      rst_n = 1;
      repeat(2) @(negedge clock);
      $display("--- Reset released ---\n");

      // T1: cold cache — miss expected
      $display("[T1] Read addr=0x00000  (cold cache — expect MISS)");
      do_read(21'h00000);

      // T2: same address — block now in cache — hit expected
      $display("\n[T2] Read addr=0x00000  (expect HIT)");
      do_read(21'h00000);

      // T3: offset 2 of same block — still TAG=0, INDEX=0 — hit
      $display("\n[T3] Read addr=0x00002  offset=2, same block  (expect HIT)");
      do_read(21'h00002);

      // T4: write to offset 1 of cached block — write hit, sets dirty
      $display("\n[T4] Write 0xDEADBEEF → addr=0x00001  (expect HIT, dirty set)");
      do_write(21'h00001, 32'hDEAD_BEEF);

      // T5: read back offset 1 — must return DEADBEEF
      $display("\n[T5] Read addr=0x00001  (expect HIT, cdout=DEADBEEF)");
      do_read(21'h00001);

      // T6: different set (INDEX=1) — miss
      $display("\n[T6] Read addr=0x00008  INDEX=1  (expect MISS)");
      do_read(21'h00008);

      // T7: fill the other 3 ways of set 0 with different tags
      $display("\n[T7] Fill ways 1-3 of set 0  (all MISS)");
      do_read(21'h00800);   // TAG=1, INDEX=0
      do_read(21'h01000);   // TAG=2, INDEX=0
      do_read(21'h01800);   // TAG=3, INDEX=0
      // After T7: set 0 has TAG=0(way0,rank3=LRU), TAG=1, TAG=2, TAG=3

      // T8: 5th tag into set 0 → evicts LRU (TAG=0 in way 0)
      $display("\n[T8] Read addr=0x02000  TAG=4 → evicts TAG=0  (expect MISS)");
      do_read(21'h02000);

      // T9: re-read TAG=0 — was evicted → miss again
      $display("\n[T9] Re-read addr=0x00000  (TAG=0 evicted — expect MISS)");
      do_read(21'h00000);

      $display("\n--- Simulation complete ---");
      $finish;
   end

   // ── Watchdog ───────────────────────────────────────────────────
   initial begin
      #500000;
      $display("WATCHDOG TIMEOUT");
      $finish;
   end

endmodule
